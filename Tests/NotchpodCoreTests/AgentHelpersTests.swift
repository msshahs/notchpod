import Foundation
import Testing
@testable import NotchpodCore

private let t0 = Date(timeIntervalSince1970: 3_000_000)
private func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

/// Recorded Claude Code hook payloads (field names from code.claude.com/docs/en/hooks), replayed through the helper's
/// mapping and the board: what the island shows at each point.
@Suite struct AgentHelperTests {
  let base: [String: Any] = ["session_id": "abc-123", "cwd": "/Users/x/Code/notchpod", "transcript_path": "/t.jsonl"]
  func hook(_ name: String, _ extra: [String: Any] = [:], details: Bool = true) -> AgentEvent? {
    AgentHook.event(agent: .claude, hook: base.merging(extra) { _, b in b }.merging(["hook_event_name": name]) { _, b in b },
                    details: details, request: nil, terminal: "")
  }
  func play(_ steps: [(Double, String, [String: Any])], on b: inout AgentBoard) {
    for (t, name, extra) in steps { if let e = hook(name, extra) { b.apply(e, now: at(t)) } }
  }

  @Test func mapsHelperHooks() {
    let start = hook("SubagentStart", ["agent_id": "agent-abc123", "agent_type": "Explore"])!
    #expect(start.kind == .helperStart && start.helper == "agent-abc123" && start.detail == "Explore")
    let stop = hook("SubagentStop", ["agent_id": "def456", "agent_type": "Explore", "last_assistant_message": "secret findings"])!
    #expect(stop.kind == .helperStop && stop.helper == "def456" && !AgentWire.encode(stop).contains("secret"))
    #expect(hook("SubagentStop", ["agent_type": "Explore"]) == nil)               // no agent_id: nothing to track
    #expect(hook("SubagentStart", ["agent_id": "bad id/../x"]) == nil)
    let inner = hook("PreToolUse", ["agent_id": "def456", "agent_type": "Explore", "tool_name": "Read", "tool_input": ["file_path": "/a/B.swift"]])!
    #expect(inner.kind == .working && inner.helper == "def456")
    let ask = hook("PermissionRequest", ["agent_id": "def456", "tool_name": "Bash", "tool_input": ["command": "make"]])!
    #expect(ask.kind == .approval && ask.helper.isEmpty)                         // approvals stay the session's
    let tasks: [[String: Any]] = [["id": "1", "type": "subagent", "status": "running"], ["id": "2", "type": "shell", "status": "running"],
                                  ["id": "3", "type": "teammate", "status": "running"]]
    #expect(hook("Stop", ["background_tasks": tasks, "session_crons": []])?.background == 2)   // a dev server isn't a helper
    #expect(hook("Stop", ["background_tasks": [] as [Any]])?.background == 0)
    #expect(hook("Stop")?.background == nil)                                     // not reported (older Claude Code)
  }

  @Test func wireCarriesHelperAndBackground() {
    let e = AgentEvent(agent: .claude, kind: .done, session: "s1", background: 3)
    #expect(AgentWire.decode(AgentWire.encode(e)) == e)
    let h = AgentEvent(agent: .claude, kind: .helperStart, session: "s1", detail: "Explore", helper: "agent-1")
    #expect(AgentWire.decode(AgentWire.encode(h)) == h)
    #expect(AgentWire.decode(#"{"v":1,"agent":"claude","kind":"working","session":"s1","bg":2}"#) == nil)   // bg only on done
    #expect(AgentWire.decode(#"{"v":1,"agent":"claude","kind":"done","session":"s1","bg":500}"#) == nil)
    #expect(AgentWire.decode(#"{"v":1,"agent":"claude","kind":"helperStop","session":"s1","helper":"a b"}"#) == nil)
  }

  /// The turn ends while a background helper works. Not "done" until the helper stops; the
  /// session clock is not reset by the next prompt.
  @Test func backgroundHelperKeepsTheSessionGoing() {
    var b = AgentBoard()
    play([(0, "SessionStart", ["source": "startup"]),
          (1, "UserPromptSubmit", ["prompt": "x"]),
          (2, "PreToolUse", ["tool_name": "Agent", "tool_input": ["description": "Find API endpoints", "run_in_background": true]]),
          (3, "SubagentStart", ["agent_id": "a1", "agent_type": "general-purpose"]),
          (4, "PostToolUse", ["tool_name": "Agent", "tool_response": ["status": "async_launched"]]),
          (5, "PreToolUse", ["agent_id": "a1", "tool_name": "Read", "tool_input": ["file_path": "/a/B.swift"]]),
          (9, "Stop", ["background_tasks": [["id": "a1", "type": "subagent", "status": "running"]]])], on: &b)
    var s = b.sessions[0]
    #expect(s.state == .done && s.waitingOnHelpers && s.active && s.displayKind == .working)
    #expect(s.status(details: true) == "Waiting for you" && s.helpersText == "1 helper working" && s.helpersSince == at(3))
    #expect(s.helpers.first?.type == "general-purpose")
    play([(60, "PreToolUse", ["agent_id": "a1", "tool_name": "Grep", "tool_input": ["pattern": "route"]])], on: &b)
    s = b.sessions[0]
    #expect(s.state == .done && s.helpers.first?.seen == at(60) && s.tool == "Agent")   // a helper's step doesn't move the session
    play([(90, "SubagentStop", ["agent_id": "a1", "agent_type": "general-purpose"])], on: &b)
    s = b.sessions[0]
    #expect(!s.active && s.status(details: true) == "Finished" && s.helpersText == nil)
    play([(120, "UserPromptSubmit", [:])], on: &b)
    #expect(b.sessions[0].started == at(0) && b.sessions[0].state == .working)   // session-level clock
  }

  @Test func foregroundHelpersAndSeveralAtOnce() {
    var b = AgentBoard()
    play([(0, "UserPromptSubmit", [:]),
          (1, "SubagentStart", ["agent_id": "a1", "agent_type": "Explore"]),
          (2, "SubagentStart", ["agent_id": "a2", "agent_type": "Plan"]),
          (2.5, "SubagentStart", ["agent_id": "a2", "agent_type": "Plan"])], on: &b)       // a teammate's next message: same helper
    #expect(b.sessions[0].helperCount == 2 && b.sessions[0].helpersText == "2 helpers working" && b.sessions[0].state == .working)
    play([(5, "SubagentStop", ["agent_id": "a1", "agent_type": "Explore"]), (6, "SubagentStop", ["agent_id": "a2", "agent_type": "Plan"]),
          (7, "Stop", ["background_tasks": [] as [Any]])], on: &b)
    #expect(!b.sessions[0].active && b.sessions[0].helperCount == 0)
  }

  @Test func stopReconcilesMissedAndUnseenHelpers() {
    var b = AgentBoard()
    play([(0, "UserPromptSubmit", [:]),
          (1, "SubagentStart", ["agent_id": "a1"]), (2, "SubagentStart", ["agent_id": "a2"]),
          (3, "PreToolUse", ["agent_id": "a2", "tool_name": "Read"]),
          (4, "Stop", ["background_tasks": [["type": "subagent"]]])], on: &b)               // a1's stop was lost
    #expect(b.sessions[0].helpers.map(\.id) == ["a2"] && b.sessions[0].untracked == 0)
    // Notchpod started after the helpers did: the Stop count is all we know.
    var c = AgentBoard()
    play([(0, "UserPromptSubmit", [:]), (1, "Stop", ["background_tasks": [["type": "subagent"], ["type": "subagent"]]])], on: &c)
    #expect(c.sessions[0].helperCount == 2 && c.sessions[0].waitingOnHelpers)
    play([(2, "SubagentStop", ["agent_id": "x9", "agent_type": ""])], on: &c)              // Claude Code's own prompt-suggestion agent
    #expect(c.sessions[0].helperCount == 2)
    play([(3, "SubagentStop", ["agent_id": "x1", "agent_type": "Explore"]), (4, "SubagentStop", ["agent_id": "x2", "agent_type": "Explore"])], on: &c)
    #expect(c.sessions[0].helperCount == 0 && !c.sessions[0].active)
  }

  @Test func silentHelpersTimeOut() {
    var b = AgentBoard()
    play([(0, "UserPromptSubmit", [:]), (1, "SubagentStart", ["agent_id": "a1"]),
          (2, "Stop", ["background_tasks": [["type": "subagent"]]])], on: &b)
    #expect(b.nextExpiry == at(1 + AgentBoard.helperStale))
    let early = b.expire(now: at(AgentBoard.staleAfter + 5))                     // longer than a plain session's 15 min
    #expect(!early && b.sessions[0].waitingOnHelpers)
    b.expire(now: at(1 + AgentBoard.helperStale))
    #expect(b.sessions.first.map { !$0.active && $0.helperCount == 0 } ?? true)
  }

  @Test func plainWordSteps() {
    func p(_ tool: String, _ d: String, _ n: Int = 1, details: Bool = true) -> String { AgentStep.phrase(tool: tool, detail: d, repeats: n, details: details) }
    #expect(p("Edit", "Island.swift") == "Editing Island.swift" && p("Edit", "Island.swift", details: false) == "Editing a file")
    #expect(p("Bash", "swift test --filter X") == "Running tests" && p("Bash", "npm test", details: false) == "Running tests")
    #expect(p("Bash", "xcodebuild -scheme A") == "Building" && p("Bash", "npm install left-pad") == "Installing packages")
    #expect(p("Bash", "git status") == "Using git" && p("Bash", "ls -la ~/x", details: false) == "Running a command")
    #expect(p("Bash", "ls -la ~/x/y") == "Running ls -la ~/x/y" && p("Bash", "") == "Running a command")
    #expect(p("Read", "A.swift", 3) == "Reading 3 files" && p("Read", "A.swift") == "Reading A.swift" && p("Read", "", details: false) == "Reading a file")
    #expect(p("WebSearch", "how to x") == "Searching the web" && p("WebFetch", "example.com", details: false) == "Reading a web page")
    #expect(p("Grep", "TODO") == "Searching for TODO" && p("Glob", "*.swift", details: false) == "Searching the code")
    #expect(p("Agent", "Find endpoints") == "Starting a helper: Find endpoints" && p("Agent", "Find endpoints", details: false) == "Starting a helper")
    #expect(p("", "Thinking") == "Thinking" && p("mcp__github__create_issue", "") == "Using github" && p("Weird", "") == "Using Weird")
    var b = AgentBoard()
    for (i, f) in ["A.swift", "B.swift", "C.swift"].enumerated() {
      b.apply(AgentEvent(agent: .claude, kind: .working, session: "s", tool: "Read", detail: f), now: at(Double(i)))
    }
    #expect(b.sessions[0].status(details: true) == "Reading 3 files")
    b.apply(AgentEvent(agent: .claude, kind: .approval, session: "s", tool: "Bash", detail: "rm x"), now: at(5))
    #expect(b.sessions[0].status(details: true) == "Waiting for approval")
  }
}

/// Settings › Agents: the per-state choice alone decides what shows; the live-status switch can turn the strip off.
@Suite struct AgentDisplayTests {
  @Test func choiceIsAuthoritative() {
    #expect(AgentDisplay.popup.popsUp && !AgentDisplay.compact.popsUp && !AgentDisplay.silent.popsUp)
    #expect(!AgentDisplay.popup.staysBeside(liveStatus: true))                  // pop-up: nothing stays
    #expect(AgentDisplay.compact.staysBeside(liveStatus: true) && !AgentDisplay.compact.staysBeside(liveStatus: false))
    #expect(!AgentDisplay.silent.staysBeside(liveStatus: true))
  }
  @Test func workingAsPopupLeavesNothingBesideTheNotch() {
    var b = AgentBoard()
    b.apply(AgentEvent(agent: .claude, kind: .working, session: "s", tool: "Edit", detail: "A.swift"), now: t0)
    func shown(_ d: [AgentEventKind: AgentDisplay], live: Bool = true) -> AgentSession? {
      b.compact { (d[$0] ?? $0.defaultDisplay).staysBeside(liveStatus: live) }
    }
    #expect(shown([.working: .popup]) == nil)                                    // Working set to Pop-up
    #expect(shown([.working: .compact])?.session == "s")
    #expect(shown([.working: .compact], live: false) == nil)
    #expect(shown([.working: .silent]) == nil)
    // Waiting on helpers follows the Working choice.
    b.apply(AgentEvent(agent: .claude, kind: .helperStart, session: "s", detail: "Explore", helper: "a1"), now: at(1))
    b.apply(AgentEvent(agent: .claude, kind: .done, session: "s", background: 1), now: at(2))
    #expect(shown([.working: .compact, .done: .popup])?.session == "s" && shown([.working: .popup, .done: .compact]) == nil)
  }
  @Test func everyChoiceIsExplained() {
    #expect(AgentDisplay.allCases.allSatisfy { $0.explanation.hasPrefix($0.title + ":") })
  }
}
