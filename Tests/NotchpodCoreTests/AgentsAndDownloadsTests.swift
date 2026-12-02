import Foundation
import Testing
@testable import NotchpodCore

private let req = "0123456789abcdef0123456789abcdef"
private let t0 = Date(timeIntervalSince1970: 1_000_000)

@Suite struct AgentWireTests {
  @Test func roundTrip() {
    let e = AgentEvent(agent: .claude, kind: .approval, session: "a1b2-c3", project: "notchpod", tool: "Bash", detail: "swift test",
                       request: req, terminal: "iTerm.app")
    #expect(AgentWire.decode(AgentWire.encode(e)) == e)
    #expect(AgentWire.encode(e).utf8.count < 400)
  }
  @Test func rejectsMalformedAndUnknown() {
    let ok = #"{"v":1,"agent":"claude","kind":"working","session":"s1"}"#
    #expect(AgentWire.decode(ok) != nil)
    for bad in ["", "{", "[]", #"{"v":2,"agent":"claude","kind":"working","session":"s1"}"#,
                #"{"v":1,"agent":"cursor","kind":"working","session":"s1"}"#,
                #"{"v":1,"agent":"claude","kind":"rm -rf","session":"s1"}"#,
                #"{"v":1,"agent":"claude","kind":"working","session":""}"#,
                #"{"v":1,"agent":"claude","kind":"working","session":"../../etc"}"#,
                #"{"v":1,"agent":"claude","kind":"working","session":"s 1"}"#,
                #"{"v":1,"agent":"claude","kind":"working","session":"s1","req":"\#(req)"}"#,        // a request only on approvals
                #"{"v":1,"agent":"claude","kind":"approval","session":"s1","req":"XYZ"}"#,
                #"{"v":"1","agent":"claude","kind":"working","session":"s1"}"#] {
      #expect(AgentWire.decode(bad) == nil, "\(bad)")
    }
    let big = #"{"v":1,"agent":"claude","kind":"working","session":"s1","detail":""# + String(repeating: "x", count: 3000) + #""}"#
    #expect(AgentWire.decode(big) == nil)                                        // over the 2 KB cap
    #expect(AgentWire.decode(#"{"v":1,"agent":"claude","kind":"working","session":"\#(String(repeating: "a", count: 65))"}"#) == nil)
  }
  @Test func cleansAndCapsText() {
    let s = #"{"v":1,"agent":"codex","kind":"working","session":"s1","project":"my‮proj\u0007ect\n\n x","detail":"\#(String(repeating: "é", count: 200))","tool":"Bash; rm","term":"vscode"}"#
    let e = AgentWire.decode(s)!
    #expect(e.project == "myproject x")                                          // bidi override, bell, newlines gone
    #expect(e.detail.count == AgentWire.maxDetail && e.detail.hasSuffix("…"))
    #expect(e.tool == "")                                                        // not a tool-like token
    #expect(e.terminal == "vscode")
  }
  @Test func replies() {
    #expect(AgentWire.parseReply(AgentWire.reply(req, .allow))! == (req, .allow))
    #expect(AgentWire.parseReply("\(req):maybe") == nil)
    #expect(AgentWire.parseReply("short:allow") == nil)
    #expect(AgentWire.parseReply("\(req):allow:extra") == nil)
  }
}

@Suite struct AgentHookTests {
  func claude(_ h: [String: Any], details: Bool = true, request: String? = nil) -> AgentEvent? {
    AgentHook.event(agent: .claude, hook: h.merging(["session_id": "abc-123", "cwd": "/Users/x/Code/notchpod"]) { a, _ in a },
                    details: details, request: request, terminal: "Apple_Terminal")
  }
  @Test func mapsClaudeEvents() {
    #expect(claude(["hook_event_name": "SessionStart", "source": "startup"])?.kind == .start)
    let pre = claude(["hook_event_name": "PreToolUse", "tool_name": "Edit", "tool_input": ["file_path": "/Users/x/Code/notchpod/Sources/Island.swift"]])!
    #expect(pre.kind == .working && pre.tool == "Edit" && pre.detail == "Island.swift" && pre.project == "notchpod" && pre.terminal == "Apple_Terminal")
    let bash = claude(["hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": ["command": "swift test\necho secret"]])!
    #expect(bash.detail == "swift test")
    let perm = claude(["hook_event_name": "PermissionRequest", "tool_name": "Bash", "tool_input": ["command": "rm -rf build"]], request: req)!
    #expect(perm.kind == .approval && perm.request == req && perm.detail == "rm -rf build")
    #expect(claude(["hook_event_name": "Notification", "notification_type": "permission_prompt"])?.kind == .approval)
    #expect(claude(["hook_event_name": "Notification", "notification_type": "idle_prompt"])?.kind == .input)
    #expect(claude(["hook_event_name": "Notification", "notification_type": "auth_success"]) == nil)
    #expect(claude(["hook_event_name": "Stop"])?.kind == .done)
    #expect(claude(["hook_event_name": "StopFailure"])?.kind == .error)
    #expect(claude(["hook_event_name": "SessionEnd", "reason": "clear"])?.kind == .end)
    #expect(claude(["hook_event_name": "PreCompact"]) == nil)
    #expect(claude(["hook_event_name": "UserPromptSubmit", "prompt": "my secret plan"])?.detail == "Thinking")
    #expect(AgentWire.encode(claude(["hook_event_name": "UserPromptSubmit", "prompt": "my secret plan"])!).contains("secret") == false)
  }
  @Test func privateModeSendsNoDetails() {
    let e = claude(["hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": ["command": "cat ~/.ssh/id_ed25519"]], details: false)!
    #expect(e.detail == "" && e.tool == "Bash")
    #expect(!AgentWire.encode(e).contains("ssh"))
  }
  @Test func needsAValidSession() {
    #expect(AgentHook.event(agent: .claude, hook: ["hook_event_name": "Stop"], details: true, request: nil, terminal: "") == nil)
    #expect(AgentHook.event(agent: .claude, hook: ["hook_event_name": "Stop", "session_id": "a/b"], details: true, request: nil, terminal: "") == nil)
  }
  @Test func codexNotify() {
    let n: [String: Any] = ["type": "agent-turn-complete", "thread-id": "t-42", "turn-id": "1", "cwd": "/w/api", "last-assistant-message": "done"]
    let e = AgentHook.event(codexNotify: n, terminal: "")!
    #expect(e.agent == .codex && e.kind == .done && e.session == "t-42" && e.project == "api" && e.detail == "")
    #expect(AgentHook.event(codexNotify: ["type": "other", "thread-id": "t"], terminal: "") == nil)
  }
  @Test func permissionOutputIsValidJSON() throws {
    for allow in [true, false] {
      let d = try JSONSerialization.jsonObject(with: Data(AgentHook.permissionOutput(allow: allow).utf8)) as! [String: Any]
      let h = d["hookSpecificOutput"] as! [String: Any], dec = h["decision"] as! [String: Any]
      #expect(h["hookEventName"] as? String == "PermissionRequest")
      #expect(dec["behavior"] as? String == (allow ? "allow" : "deny"))
    }
  }
}

@Suite struct RateLimiterTests {
  @Test func burstThenRefill() {
    var r = RateLimiter(capacity: 20, perSecond: 5)
    let passed = (0..<100).filter { _ in r.allow(now: t0) }.count
    #expect(passed == 20)                                         // a flood at one instant: only the burst passes
    let half = r.allow(now: t0.addingTimeInterval(0.1)); #expect(!half)   // 0.5 token
    let one = r.allow(now: t0.addingTimeInterval(0.2)); #expect(one)      // 1 token back
    var r2 = RateLimiter(capacity: 20, perSecond: 5)
    let steady = (0..<50).filter { r2.allow(now: t0.addingTimeInterval(Double($0) * 0.2)) }.count
    #expect(steady == 50)                                         // 5 a second is always fine
  }
}

@Suite struct AgentBoardTests {
  func ev(_ k: AgentEventKind, _ s: String = "s1", tool: String = "", detail: String = "", request: String? = nil, agent: AgentKind = .claude) -> AgentEvent {
    AgentEvent(agent: agent, kind: k, session: s, project: "proj-\(s)", tool: tool, detail: detail, request: request)
  }
  @Test func sessionLifecycle() {
    var b = AgentBoard()
    let st = b.apply(ev(.start), now: t0); #expect(st?.state == .start)
    b.apply(ev(.working, detail: "Thinking"), now: t0.addingTimeInterval(1))
    let s = b.apply(ev(.working, tool: "Edit", detail: "A.swift"), now: t0.addingTimeInterval(2))!
    #expect(s.state == .working && s.tool == "Edit" && s.detail == "A.swift" && s.steps == 1 && s.started == t0)
    b.apply(ev(.working), now: t0.addingTimeInterval(3))                          // PostToolUse: keeps the step text
    #expect(b.sessions[0].detail == "A.swift")
    let a = b.apply(ev(.approval, tool: "Bash", detail: "make", request: req), now: t0.addingTimeInterval(4))!
    #expect(a.attention && a.request == req)
    b.apply(ev(.approval), now: t0.addingTimeInterval(10))                        // the permission_prompt notification
    #expect(b.sessions[0].request == req)                                         // keeps the pending request
    b.answered(a.id, now: t0.addingTimeInterval(11))
    #expect(b.sessions[0].state == .working && b.sessions[0].request == nil)
    b.apply(ev(.done), now: t0.addingTimeInterval(20))
    #expect(!b.sessions[0].active && b.compact(visible: { _ in true }) == nil)
    b.apply(ev(.working, detail: "Thinking"), now: t0.addingTimeInterval(30))   // a new turn: the session clock runs on
    #expect(b.sessions[0].started == t0 && b.sessions[0].steps == 0)
    let e1 = b.apply(ev(.end), now: t0.addingTimeInterval(40)); #expect(e1 == nil && b.sessions.isEmpty)
    let e2 = b.apply(ev(.end, "never-seen"), now: t0); #expect(e2 == nil && b.sessions.isEmpty)
    let e3 = b.apply(ev(.test), now: t0); #expect(e3 == nil && b.sessions.isEmpty)
  }
  @Test func compactPrefersAttentionAndRespectsSilent() {
    var b = AgentBoard()
    b.apply(ev(.working, "a", tool: "Read"), now: t0)
    b.apply(ev(.input, "b"), now: t0.addingTimeInterval(1))
    b.apply(ev(.working, "c", tool: "Bash", agent: .codex), now: t0.addingTimeInterval(2))
    #expect(b.compact(visible: { _ in true })?.session == "b")                  // needs you beats more recent work
    #expect(b.compact(visible: { $0 != .input })?.session == "c")                // input set to silent
    #expect(b.compact(visible: { _ in false }) == nil)
    #expect(b.activeCount(visible: { _ in true }) == 3)
    #expect(Set(b.sessions.map(\.id)).count == 3)                                // same id, other agent = other session
  }
  @Test func capsSessions() {
    var b = AgentBoard()
    for i in 0..<AgentBoard.maxSessions { b.apply(ev(.working, "w\(i)"), now: t0.addingTimeInterval(Double(i))) }
    let x1 = b.apply(ev(.working, "extra"), now: t0.addingTimeInterval(20)); #expect(x1 == nil)  // all busy: the newcomer is ignored
    b.apply(ev(.done, "w0"), now: t0.addingTimeInterval(21))
    let x2 = b.apply(ev(.working, "extra"), now: t0.addingTimeInterval(22)); #expect(x2 != nil)  // a finished one makes room
    #expect(b.sessions.count == AgentBoard.maxSessions && !b.sessions.contains { $0.session == "w0" })
  }
  @Test func expiresWithOneShot() {
    var b = AgentBoard()
    b.apply(ev(.working, "a"), now: t0)
    b.apply(ev(.done, "b"), now: t0)
    #expect(b.nextExpiry == t0.addingTimeInterval(AgentBoard.staleAfter))
    let c1 = b.expire(now: t0.addingTimeInterval(60)); #expect(!c1)
    let c2 = b.expire(now: t0.addingTimeInterval(AgentBoard.staleAfter)); #expect(c2 && b.sessions.map(\.session) == ["b"])
    #expect(b.nextExpiry == t0.addingTimeInterval(AgentBoard.keepFinished))
    b.expire(now: t0.addingTimeInterval(AgentBoard.keepFinished))
    #expect(b.sessions.isEmpty && b.nextExpiry == nil)
  }
  @Test func floodDoesNotGrowTheBoard() {
    var b = AgentBoard(), r = RateLimiter()
    for i in 0..<10_000 where r.allow(now: t0) { b.apply(ev(.working, "s\(i)"), now: t0) }
    #expect(b.sessions.count <= AgentBoard.maxSessions)
  }
  @Test func verbs() {
    #expect(AgentStep.verb(tool: "Bash") == "Running" && AgentStep.verb(tool: "MultiEdit") == "Editing" && AgentStep.verb(tool: "") == "Working")
  }
}

@Suite struct DownloadTests {
  @Test func names() {
    #expect(DownloadName.display("Movie.mp4.download") == "Movie.mp4")
    #expect(DownloadName.display("setup.dmg.crdownload") == "setup.dmg")
    #expect(DownloadName.display("Unconfirmed 812345.crdownload") == "Download")
    #expect(DownloadName.display("photo.jpg.part") == "photo.jpg")
    #expect(DownloadName.display("a.zip.opdownload") == "a.zip")
    #expect(DownloadName.display("report.pdf") == nil)
    #expect(DownloadName.display(".crdownload") == nil && DownloadName.display(".hidden.part") == nil)
  }
  @Test func growthRenameAndFinish() {
    var t = DownloadTracker()
    let u1 = t.update([.init(file: "Unconfirmed 1.crdownload", bytes: 1_000_000)], now: t0); #expect(u1.isEmpty)
    #expect(t.items[0].name == "Download" && t.items[0].rate == 0)
    // Chrome renames to the real name: the item carries over (rate measured), nothing "finished".
    let u2 = t.update([.init(file: "big.dmg.crdownload", bytes: 3_000_000)], now: t0.addingTimeInterval(1)); #expect(u2.isEmpty)
    #expect(t.items[0].name == "big.dmg" && t.items[0].rate == 2_000_000)
    _ = t.update([.init(file: "big.dmg.crdownload", bytes: 5_000_000), .init(file: "s.zip.download", bytes: 10, total: 40)], now: t0.addingTimeInterval(2))
    #expect(t.items[0].rate == 2_000_000 && t.items[1].fraction == 0.25)
    let done = t.update([.init(file: "s.zip.download", bytes: 40, total: 40)], now: t0.addingTimeInterval(3))
    #expect(done == ["big.dmg"] && t.items.count == 1)
    let u3 = t.update([], now: t0.addingTimeInterval(4)); #expect(u3 == ["s.zip"] && t.items.isEmpty)
  }
  @Test func sizes() {
    #expect(byteText(830_000) == "830 KB" && byteText(12_400_000) == "12.4 MB" && byteText(250_000_000) == "250 MB" && byteText(1_500_000_000) == "1.5 GB")
  }
}

@Suite struct ArrivedDownloadTests {
  @Test func newPlainFilesCountTempAndHiddenDoNot() {
    let before: Set<String> = ["old.pdf", "notes.txt"]
    let now: Set<String> = ["old.pdf", "notes.txt", "photo.jpg", "slack-file.zip", ".DS_Store", "big.iso.crdownload"]
    #expect(DownloadName.arrived(previous: before, current: now) == ["photo.jpg", "slack-file.zip"])
    #expect(DownloadName.arrived(previous: now, current: now).isEmpty)
  }
}

@Suite struct AgentTerminalTests {
  @Test func appFromTheHookEnvironment() {
    // VS Code's terminal and its Claude Code panel carry VS Code's bundle id.
    #expect(AgentTerminal.app(environment: ["__CFBundleIdentifier": "com.microsoft.VSCode", "TERM_PROGRAM": "vscode"]) == "com.microsoft.VSCode")
    // Cursor also says TERM_PROGRAM=vscode: the bundle id wins.
    #expect(AgentTerminal.app(environment: ["__CFBundleIdentifier": "com.todesktop.230313mzl4w4u92", "TERM_PROGRAM": "vscode"]) == "com.todesktop.230313mzl4w4u92")
    #expect(AgentTerminal.app(environment: ["TERM_PROGRAM": "Apple_Terminal"]) == "com.apple.Terminal")
    #expect(AgentTerminal.app(environment: ["__CFBundleIdentifier": "bad id;rm", "TERM_PROGRAM": "iTerm.app"]) == "com.googlecode.iterm2")
    #expect(AgentTerminal.app(environment: [:]).isEmpty)
  }
  @Test func folderOnlyForEditorsAndNeverPrivate() {
    #expect(AgentTerminal.path(app: "com.microsoft.VSCode", cwd: "/Users/u/notchpod", details: true) == "/Users/u/notchpod")
    #expect(AgentTerminal.path(app: "com.microsoft.VSCode", cwd: "/Users/u/notchpod", details: false).isEmpty)
    #expect(AgentTerminal.path(app: "com.apple.Terminal", cwd: "/Users/u/notchpod", details: true).isEmpty)
    #expect(AgentTerminal.path(app: "com.microsoft.VSCode", cwd: "relative/dir", details: true).isEmpty)
    #expect(AgentTerminal.path(app: "com.microsoft.VSCode", cwd: "/Users/u/../etc", details: true).isEmpty)
    #expect(AgentTerminal.focusURL(app: "com.microsoft.VSCode", path: "/Users/u/My Project")?.absoluteString == "vscode://file/Users/u/My%20Project")
    #expect(AgentTerminal.focusURL(app: "com.apple.Terminal", path: "/Users/u/p") == nil)
    #expect(AgentTerminal.focusURL(app: "com.microsoft.VSCode", path: "") == nil)
  }
  @Test func travelsValidatedAndLengthLimited() {
    let e = AgentEvent(agent: .claude, kind: .working, session: "s1", project: "notchpod", app: "com.microsoft.VSCode", path: "/Users/u/notchpod")
    #expect(AgentWire.decode(AgentWire.encode(e)) == e)
    func with(_ app: String, _ path: String) -> AgentEvent? {
      AgentWire.decode(#"{"v":1,"agent":"claude","kind":"working","session":"s1","app":"\#(app)","path":"\#(path)"}"#)
    }
    #expect(with("com.x.Y", "/a")?.app == "com.x.Y")
    #expect(with("not a bundle", "/a")?.app == "")                       // dropped, the event still counts
    #expect(with(String(repeating: "a.", count: 40), "/a")?.app == "")   // over 64
    #expect(with("com.x.Y", "/a/\\u202e")?.path == "")                  // a bidi override
    #expect(with("com.x.Y", "/" + String(repeating: "a", count: 600))?.path == "")   // over 512 bytes
    var board = AgentBoard()
    _ = board.apply(e, now: Date())
    #expect(board.sessions.first?.app == "com.microsoft.VSCode" && board.sessions.first?.path == "/Users/u/notchpod")
  }
}
