import Foundation

// MARK: AI agents in the notch
//
// Transport (local only, measured 2026-11-29): the bundled helper `notchpod-agent` (sandboxed CLI) is run by the
// agent's hook, turns the hook's JSON into one small `AgentEvent` and posts it as a distributed notification whose
// *object* is a JSON string (sandboxed processes may not post a userInfo). Notchpod (sandboxed) observes that one
// name. Approvals: the helper waits for Notchpod's reply on a second name, object "<request>:<answer>".
// Everything that arrives is untrusted (any local process can post): `AgentWire.decode` validates and size-limits
// every field, `RateLimiter` caps the rate, `AgentBoard` caps the sessions.

public enum AgentKind: String, CaseIterable, Sendable, Identifiable {
  case claude, codex
  public var id: String { rawValue }
  public var title: String { switch self { case .claude: "Claude Code"; case .codex: "Codex" } }
  /// Generic glyphs, not the companies' logos.
  public var symbol: String { switch self { case .claude: "sparkle"; case .codex: "chevron.left.forwardslash.chevron.right" } }
}

/// What happened in a session. `test` is the Connect sheet's sample event; `end` removes the session.
/// `helperStart` / `helperStop`: a sub-agent (Claude Code's SubagentStart / SubagentStop) began or ended.
public enum AgentEventKind: String, CaseIterable, Sendable, Identifiable {
  case start, working, approval, input, done, error, end, test, helperStart, helperStop
  public var id: String { rawValue }
  /// The six the user can set to pop-up / beside the notch / silent (Settings › Agents).
  public static let configurable: [AgentEventKind] = [.start, .working, .approval, .input, .done, .error]
  public var title: String {
    switch self {
    case .start: "Session started"; case .working: "Working (each step)"; case .approval: "Waiting for approval"
    case .input: "Needs your input"; case .done: "Finished"; case .error: "Error"; case .end: "Session ended"; case .test: "Test"
    case .helperStart: "Helper started"; case .helperStop: "Helper finished"
    }
  }
  /// Short status for the closed notch and the rows.
  public var status: String {
    switch self {
    case .start: "Started"; case .working: "Working"; case .approval: "Approve?"; case .input: "Needs you"
    case .done: "Done"; case .error: "Error"; case .end: "Ended"; case .test: "Test"; case .helperStart, .helperStop: "Working"
    }
  }
  public var defaultDisplay: AgentDisplay {
    switch self { case .start, .working: .compact; case .end, .test, .helperStart, .helperStop: .silent; default: .popup }
  }
}

/// How a state shows: a brief pop-up (then nothing stays), a live status beside the notch for as long as the state
/// lasts, or nothing outside the open island. The choice per state is the only rule; "Show a live status beside the
/// notch" (on by default) can turn every live status off.
public enum AgentDisplay: String, CaseIterable, Sendable {
  case popup, compact, silent
  public var title: String { switch self { case .popup: "Pop-up"; case .compact: "Beside the notch"; case .silent: "Silent" } }
  public var explanation: String {
    switch self {
    case .popup: "Pop-up: shows for about 2 seconds, then nothing stays."
    case .compact: "Beside the notch: a small live status while that state lasts."
    case .silent: "Silent: only in the open island."
    }
  }
  /// A state change shows a pop-up.
  public var popsUp: Bool { self == .popup }
  /// The state keeps a live status beside the notch.
  public func staysBeside(liveStatus: Bool) -> Bool { liveStatus && self == .compact }
}

/// One validated event. Every string is cleaned and capped (see `AgentWire`).
public struct AgentEvent: Equatable, Sendable {
  public var agent: AgentKind
  public var kind: AgentEventKind
  public var session: String      // the agent's session / thread id, [A-Za-z0-9._-]{1,64}
  public var project: String      // the folder name the session runs in (never the full path)
  public var tool: String         // "Bash", "Edit"… or ""
  public var detail: String       // "Island.swift", "swift test"… or "" (private)
  public var request: String?     // approvals only: 32 hex chars, the helper is waiting for an answer
  public var terminal: String     // $TERM_PROGRAM of the session ("Apple_Terminal", "iTerm.app", "vscode"…)
  public var helper: String       // the sub-agent the event comes from (Claude Code's agent_id), "" = the main agent
  public var background: Int?     // Stop only: sub-agents still running in the background (nil = not reported)
  public var app: String          // bundle id of the app the session runs in ("com.microsoft.VSCode"), see `AgentTerminal`
  public var path: String         // the session's folder, only for editors that can focus its window (`AgentTerminal.folderSchemes`)

  public init(agent: AgentKind, kind: AgentEventKind, session: String, project: String = "", tool: String = "", detail: String = "",
              request: String? = nil, terminal: String = "", helper: String = "", background: Int? = nil, app: String = "", path: String = "") {
    self.agent = agent; self.kind = kind; self.session = session; self.project = project; self.tool = tool; self.detail = detail
    self.request = request; self.terminal = terminal; self.helper = helper; self.background = background; self.app = app; self.path = path
  }
}

public enum AgentWire {
  public static let eventName = "app.notchpod.agent.event", replyName = "app.notchpod.agent.reply"
  /// Largest object string accepted (the helper sends ~200–400 bytes).
  public static let maxBytes = 2048
  public static let maxProject = 48, maxDetail = 80, maxTool = 40, maxTerminal = 32, maxSession = 64, maxBackground = 99
  public static let maxApp = 64, maxPath = 512

  public enum Answer: String, Sendable { case wait, skip, allow, deny, ask }

  public static func encode(_ e: AgentEvent) -> String {
    var d: [String: Any] = ["v": 1, "agent": e.agent.rawValue, "kind": e.kind.rawValue, "session": e.session]
    if !e.project.isEmpty { d["project"] = e.project }
    if !e.tool.isEmpty { d["tool"] = e.tool }
    if !e.detail.isEmpty { d["detail"] = e.detail }
    if let r = e.request { d["req"] = r }
    if !e.terminal.isEmpty { d["term"] = e.terminal }
    if !e.helper.isEmpty { d["helper"] = e.helper }
    if let b = e.background { d["bg"] = b }
    if !e.app.isEmpty { d["app"] = e.app }
    if !e.path.isEmpty { d["path"] = e.path }
    let data = (try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys])) ?? Data()
    return String(decoding: data, as: UTF8.self)
  }

  /// nil for anything malformed, oversized, of an unknown version / agent / kind, or with a bad id.
  public static func decode(_ s: String) -> AgentEvent? {
    guard s.utf8.count <= maxBytes, let data = s.data(using: .utf8),
          let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          d["v"] as? Int == 1,
          let agent = (d["agent"] as? String).flatMap(AgentKind.init(rawValue:)),
          let kind = (d["kind"] as? String).flatMap(AgentEventKind.init(rawValue:)),
          let session = d["session"] as? String, isID(session) else { return nil }
    let req = d["req"] as? String
    if let req, !(kind == .approval && isRequest(req)) { return nil }   // a request only on an approval, well formed
    let helper = d["helper"] as? String ?? ""
    if !helper.isEmpty && !isID(helper) { return nil }
    let bg = d["bg"] as? Int
    if let bg, !(kind == .done && (0...maxBackground).contains(bg)) { return nil }
    return AgentEvent(agent: agent, kind: kind, session: session,
                      project: clean(d["project"] as? String ?? "", max: maxProject),
                      tool: token(d["tool"] as? String ?? "", max: maxTool),
                      detail: clean(d["detail"] as? String ?? "", max: maxDetail),
                      request: req, terminal: token(d["term"] as? String ?? "", max: maxTerminal), helper: helper, background: bg,
                      app: AgentTerminal.bundleID(d["app"] as? String ?? ""), path: AgentTerminal.folder(d["path"] as? String ?? ""))
  }

  public static func reply(_ request: String, _ a: Answer) -> String { "\(request):\(a.rawValue)" }
  public static func parseReply(_ s: String) -> (request: String, answer: Answer)? {
    let p = s.split(separator: ":", omittingEmptySubsequences: false)
    guard p.count == 2, isRequest(String(p[0])), let a = Answer(rawValue: String(p[1])) else { return nil }
    return (String(p[0]), a)
  }

  public static func isID(_ s: String) -> Bool {
    !s.isEmpty && s.count <= maxSession && s.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "._-".unicodeScalars.contains($0)) }
  }
  public static func isRequest(_ s: String) -> Bool { s.count == 32 && s.unicodeScalars.allSatisfy { "0123456789abcdef".unicodeScalars.contains($0) } }

  /// Display text: control and format characters (incl. bidi overrides) dropped, whitespace runs → one space, capped.
  public static func clean(_ s: String, max: Int) -> String {
    var out = String.UnicodeScalarView(), space = false
    for u in s.unicodeScalars.prefix(max * 4) {
      if CharacterSet.whitespacesAndNewlines.contains(u) { space = !out.isEmpty; continue }
      if CharacterSet.controlCharacters.contains(u) || u.properties.generalCategory == .format { continue }
      if space { out.append(" "); space = false }
      out.append(u)
    }
    let t = String(out)
    return t.count <= max ? t : String(t.prefix(max - 1)) + "…"
  }
  /// Identifier-like text (tool names, $TERM_PROGRAM): ASCII letters, digits and `._:- `, else "".
  static func token(_ s: String, max: Int) -> String {
    s.count <= max && s.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "._:- ".unicodeScalars.contains($0)) }) ? s : ""
  }
}

// MARK: Which app a session runs in

/// From the hook's environment (the helper reads it): `__CFBundleIdentifier` (macOS sets it for every process an app
/// starts, so a terminal tab, VS Code's terminal or its Claude Code panel all carry their app), else `$TERM_PROGRAM`.
/// Window-level focus without Accessibility or Apple Events exists only for editors that open a folder by URL.
public enum AgentTerminal {
  /// `$TERM_PROGRAM` → bundle id, for a session without `__CFBundleIdentifier` (started by launchd, ssh, tmux server…).
  public static let byTermProgram: [String: String] = [
    "Apple_Terminal": "com.apple.Terminal", "iTerm.app": "com.googlecode.iterm2", "vscode": "com.microsoft.VSCode",
    "ghostty": "com.mitchellh.ghostty", "WarpTerminal": "dev.warp.Warp-Stable", "WezTerm": "com.github.wez.wezterm", "zed": "dev.zed.Zed"]
  /// Short names for the card ("VS Code", not "Visual Studio Code"); others use the app's own name.
  public static let names: [String: String] = [
    "com.apple.Terminal": "Terminal", "com.googlecode.iterm2": "iTerm", "com.microsoft.VSCode": "VS Code",
    "com.microsoft.VSCodeInsiders": "VS Code Insiders", "com.todesktop.230313mzl4w4u92": "Cursor", "com.mitchellh.ghostty": "Ghostty",
    "dev.warp.Warp-Stable": "Warp", "com.github.wez.wezterm": "WezTerm", "dev.zed.Zed": "Zed"]
  /// Editors whose URL `<scheme>://file<folder>` brings the window that has the folder open to the front.
  public static let folderSchemes: [String: String] = [
    "com.microsoft.VSCode": "vscode", "com.microsoft.VSCodeInsiders": "vscode-insiders", "com.todesktop.230313mzl4w4u92": "cursor"]

  /// The session's app from its environment; "" if neither variable names one.
  public static func app(environment env: [String: String]) -> String {
    let b = bundleID(env["__CFBundleIdentifier"] ?? "")
    return b.isEmpty ? byTermProgram[env["TERM_PROGRAM"] ?? ""] ?? "" : b
  }
  /// The folder to send: only for an editor that can focus it by URL, and not with `--private`.
  public static func path(app: String, cwd: String?, details: Bool) -> String {
    details && folderSchemes[app] != nil ? folder(cwd ?? "") : ""
  }

  /// `com.example.App`: ASCII letters, digits, `.` and `-`, at least one dot, at most 64; else "".
  public static func bundleID(_ s: String) -> String {
    s.count <= AgentWire.maxApp && s.contains(".") && !s.hasPrefix(".")
      && s.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || ".-".unicodeScalars.contains($0)) }) ? s : ""
  }
  /// An absolute folder path without control characters or `..` parts, at most 512 bytes; else "".
  public static func folder(_ s: String) -> String {
    s.hasPrefix("/") && s.utf8.count <= AgentWire.maxPath && !s.split(separator: "/").contains("..")
      && !s.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || $0.properties.generalCategory == .format }) ? s : ""
  }
  /// `vscode://file/Users/me/notchpod` for an editor session with a folder, else nil.
  public static func focusURL(app: String, path: String) -> URL? {
    guard let scheme = folderSchemes[app], !folder(path).isEmpty,
          let p = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
    return URL(string: "\(scheme)://file\(p)")
  }
}

// MARK: Hook payloads → events (used by the helper; tested here)

public enum AgentHook {
  /// Claude Code hooks (and Codex hooks, which use the same field names) from their stdin JSON. nil = nothing to show.
  /// `details: false` (the helper's `--private`) never puts file names or commands into the event.
  public static func event(agent: AgentKind, hook h: [String: Any], details: Bool, request: String?, terminal: String) -> AgentEvent? {
    let name = h["hook_event_name"] as? String ?? ""
    let session = ["session_id", "thread_id", "thread-id", "conversation_id"].lazy.compactMap { h[$0] as? String }.first ?? ""
    let tool = h["tool_name"] as? String ?? ""
    let input = h["tool_input"] as? [String: Any] ?? [:]
    let helper = (h["agent_id"] as? String).flatMap { AgentWire.isID($0) ? $0 : nil } ?? ""
    let agentType = AgentWire.clean(h["agent_type"] as? String ?? "", max: AgentWire.maxTool)
    let kind: AgentEventKind, step: String
    var background: Int?
    switch name {
    case "SessionStart": kind = .start; step = ""
    case "UserPromptSubmit": kind = .working; step = "Thinking"   // the prompt itself is never sent
    case "SubagentStart": kind = .helperStart; step = agentType   // "Explore", "general-purpose": a type, never the task
    case "SubagentStop": kind = .helperStop; step = agentType
    case "PreToolUse": kind = .working; step = details ? detail(tool: tool, input: input) : ""
    case "PostToolUse", "PostToolUseFailure": kind = .working; step = ""
    case "PermissionRequest": kind = .approval; step = details ? detail(tool: tool, input: input) : ""
    case "Notification":
      switch h["notification_type"] as? String ?? "" {
      case "permission_prompt": kind = .approval
      case "idle_prompt": kind = .input
      case let t where t.hasPrefix("elicitation"): kind = .input
      default: return nil
      }
      step = ""
    case "Stop":
      kind = .done; step = ""
      // Background work that keeps the session going after the turn: sub-agents (and agent-team / workflow tasks).
      if let tasks = h["background_tasks"] as? [[String: Any]] {
        background = min(AgentWire.maxBackground, tasks.filter { ["subagent", "teammate", "workflow"].contains($0["type"] as? String ?? "") }.count)
      }
    case "StopFailure": kind = .error; step = ""
    case "SessionEnd": kind = .end; step = ""
    default: return nil
    }
    // Inside a sub-agent only its own start/stop and tool steps are marked with it; approvals and notifications
    // stay the session's (they need you either way).
    let fromHelper = ["SubagentStart", "SubagentStop", "PreToolUse", "PostToolUse", "PostToolUseFailure"].contains(name)
    let e = AgentEvent(agent: agent, kind: kind, session: String(session.prefix(AgentWire.maxSession)), project: project(h["cwd"] as? String),
                       tool: name == "PreToolUse" || name == "PermissionRequest" ? tool : "", detail: step,
                       request: name == "PermissionRequest" ? request : nil, terminal: terminal,
                       helper: fromHelper ? helper : "", background: background)
    if (kind == .helperStart || kind == .helperStop) && e.helper.isEmpty { return nil }
    return AgentWire.isID(e.session) ? e : nil
  }

  /// Codex `notify` (one JSON argument): only `agent-turn-complete` exists, so that is "done".
  public static func event(codexNotify n: [String: Any], terminal: String) -> AgentEvent? {
    guard n["type"] as? String == "agent-turn-complete", let id = (n["thread-id"] ?? n["thread_id"]) as? String, AgentWire.isID(id) else { return nil }
    return AgentEvent(agent: .codex, kind: .done, session: id, project: project(n["cwd"] as? String), terminal: terminal)
  }

  static func project(_ cwd: String?) -> String {
    guard let cwd, !cwd.isEmpty else { return "" }
    return AgentWire.clean(URL(fileURLWithPath: cwd).lastPathComponent, max: AgentWire.maxProject)
  }

  /// A short, display-only description of a tool call: a file name, the first line of a command, a search pattern.
  public static func detail(tool: String, input: [String: Any]) -> String {
    func s(_ k: String) -> String? { (input[k] as? String).flatMap { $0.isEmpty ? nil : $0 } }
    let raw: String? = switch tool {
    case "Bash": s("command").map { String($0.split(separator: "\n", omittingEmptySubsequences: true).first ?? "") }
    case "Edit", "Write", "Read", "MultiEdit", "NotebookEdit": (s("file_path") ?? s("notebook_path")).map { URL(fileURLWithPath: $0).lastPathComponent }
    case "Grep", "Glob": s("pattern")
    case "WebFetch": s("url").flatMap { URL(string: $0)?.host }
    case "WebSearch": s("query")
    case "Task", "Agent": s("description")
    default: (s("file_path") ?? s("path")).map { URL(fileURLWithPath: $0).lastPathComponent } ?? s("command")
    }
    return AgentWire.clean(raw ?? "", max: AgentWire.maxDetail)
  }

  /// What the helper prints for a PermissionRequest answer (Claude Code hooks: hookSpecificOutput.decision).
  public static func permissionOutput(allow: Bool) -> String {
    allow ? #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"#
      : #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"Denied from Notchpod."}}}"#
  }
}

/// A step in plain words. `details: false` never names a file, command, pattern or site (the "Show file names and
/// commands" setting off, and always beside the closed notch); the kind of step still shows ("Running tests").
public enum AgentStep {
  public static func verb(tool: String) -> String {
    switch tool {
    case "Bash": "Running"; case "Edit", "Write", "MultiEdit", "NotebookEdit": "Editing"; case "Read": "Reading"
    case "Grep", "Glob": "Searching"; case "WebFetch", "WebSearch": "Browsing"; case "Task", "Agent": "Delegating"
    case "TodoWrite": "Planning"; case "": "Working"; default: tool
    }
  }

  /// "Editing Island.swift", "Running tests", "Reading 3 files", "Searching the web". `repeats`: how many times in a
  /// row this tool ran (consecutive reads read as one step over several files).
  public static func phrase(tool: String, detail: String, repeats: Int = 1, details: Bool) -> String {
    let d = detail == "Thinking" ? "" : detail
    let shown = details && !d.isEmpty
    switch tool {
    case "": return "Thinking"   // a new prompt, before the first tool
    case "Bash": return command(d, details: details)
    case "Edit", "MultiEdit", "NotebookEdit": return shown ? "Editing \(d)" : "Editing a file"
    case "Write": return shown ? "Writing \(d)" : "Writing a file"
    case "Read": return repeats > 1 ? "Reading \(repeats) files" : shown ? "Reading \(d)" : "Reading a file"
    case "Grep", "Glob": return shown ? "Searching for \(d)" : "Searching the code"
    case "WebSearch": return "Searching the web"
    case "WebFetch": return shown ? "Reading \(d)" : "Reading a web page"
    case "Task", "Agent": return shown ? "Starting a helper: \(d)" : "Starting a helper"
    case "TodoWrite", "TaskCreate", "TaskUpdate": return "Planning"
    case "SubagentHandback": return "Wrapping up"
    case "Skill": return "Using a skill"
    default:
      if tool.hasPrefix("mcp__") { return "Using \(tool.split(separator: "_", omittingEmptySubsequences: true).dropFirst().first ?? "a tool")" }
      return "Using \(tool)"
    }
  }

  /// A shell command by what it does; with details, unrecognised commands show their first words.
  static func command(_ c: String, details: Bool) -> String {
    let l = " " + c.lowercased() + " "
    func has(_ words: [String]) -> Bool { words.contains { l.contains($0) } }
    if has([" test ", " tests ", "pytest", "jest", "vitest", " rspec", "xcodebuild test", "ctest"]) { return "Running tests" }
    if has([" build ", "xcodebuild", " make ", " tsc ", "webpack", " vite build"]) { return "Building" }
    if has([" install ", " npm i ", " pip3 install", " add "]) && has([" npm ", " pnpm ", " yarn ", " pip", " brew ", " cargo ", " bun "]) { return "Installing packages" }
    if l.hasPrefix(" git ") { return "Using git" }
    if c.isEmpty || !details { return "Running a command" }
    return "Running \(c.split(separator: " ").prefix(3).joined(separator: " "))"
  }
}

// MARK: Rate limit

/// Token bucket: `capacity` events at once, refilled at `perSecond`. Beyond that, events are dropped.
public struct RateLimiter: Sendable {
  public let capacity: Double, perSecond: Double
  private var tokens: Double
  private var last: Date?
  public init(capacity: Double = 20, perSecond: Double = 5) { self.capacity = capacity; self.perSecond = perSecond; tokens = capacity }
  public mutating func allow(now: Date) -> Bool {
    if let last { tokens = min(capacity, tokens + max(0, now.timeIntervalSince(last)) * perSecond) }
    last = now
    guard tokens >= 1 else { return false }
    tokens -= 1
    return true
  }
}

// MARK: Sessions (event → UI state machine)

/// A sub-agent at work for a session (Claude Code's agent_id), possibly in the background after the turn ended.
public struct AgentHelper: Equatable, Sendable, Identifiable {
  public var id: String
  public var type: String            // "Explore", "general-purpose"… or "" when not reported
  public var started: Date, seen: Date
}

public struct AgentSession: Equatable, Sendable, Identifiable {
  public var agent: AgentKind
  public var session: String
  public var project: String
  public var state: AgentEventKind       // start, working, approval, input, done, error
  public var tool = "", detail = ""
  public var request: String?            // an approval the helper is waiting on
  public var terminal = ""
  public var app = "", path = ""         // see AgentEvent
  public var started: Date, updated: Date   // started: the session's start (not reset per prompt)
  public var steps = 0                   // tool calls in this turn (the only "progress" an agent reports)
  public var repeats = 0                 // the same tool this many times in a row ("Reading 3 files")
  public var helpers: [AgentHelper] = [] // sub-agents running now, oldest first
  public var untracked = 0               // background sub-agents the Stop hook reported that we never saw start
  public var id: String { "\(agent.rawValue):\(session)" }
  public var helperCount: Int { helpers.count + untracked }
  /// The turn ended but sub-agents still work: "Waiting for you · 2 helpers working", not "Done".
  public var waitingOnHelpers: Bool { state == .done && helperCount > 0 }
  public var active: Bool { [.start, .working, .approval, .input].contains(state) || waitingOnHelpers }
  public var attention: Bool { state == .approval || state == .input }
  public var title: String { project.isEmpty ? agent.title : project }
  /// Which per-state display choice applies: waiting on helpers counts as working.
  public var displayKind: AgentEventKind { waitingOnHelpers ? .working : state }

  /// The step in plain words (see `AgentStep.phrase`), or the state when there is no step.
  public func status(details: Bool) -> String {
    switch state {
    case .working: AgentStep.phrase(tool: tool, detail: detail, repeats: repeats, details: details)
    case .start: "Started"
    case .approval: "Waiting for approval"
    case .input: "Needs your input"
    case .done: waitingOnHelpers ? "Waiting for you" : "Finished"
    case .error: "Stopped with an error"
    default: state.status
    }
  }
  /// "2 helpers working" (nil without helpers).
  public var helpersText: String? {
    helperCount == 0 ? nil : helperCount == 1 ? "1 helper working" : "\(helperCount) helpers working"
  }
  /// When the oldest running helper started (its elapsed time).
  public var helpersSince: Date? { helpers.map(\.started).min() }
}

public struct AgentBoard: Equatable, Sendable {
  public static let maxSessions = 8, maxHelpers = 32
  public static let staleAfter: TimeInterval = 15 * 60     // a working session silent this long is dropped (closed terminal)
  public static let helperStale: TimeInterval = 30 * 60    // a helper silent this long is taken as finished (its stop was lost)
  public static let keepFinished: TimeInterval = 30 * 60   // finished rows stay this long
  public private(set) var sessions: [AgentSession] = []    // most recently updated first
  public init() {}

  /// Applies one event. Returns the session after it, or nil when the event was dropped or removed the session.
  @discardableResult public mutating func apply(_ e: AgentEvent, now: Date) -> AgentSession? {
    if e.kind == .test { return nil }
    let id = "\(e.agent.rawValue):\(e.session)"
    guard let i = sessions.firstIndex(where: { $0.id == id }) else {
      guard e.kind != .end && e.kind != .helperStop else { return nil }
      if sessions.count >= Self.maxSessions {
        guard let old = sessions.lastIndex(where: { !$0.active }) else { return nil }   // all busy: ignore newcomers
        sessions.remove(at: old)
      }
      // Seen first from a helper (Notchpod started mid-session): the session is working.
      let first = e.kind == .helperStart || !e.helper.isEmpty ? AgentEventKind.working : e.kind
      var s = AgentSession(agent: e.agent, session: e.session, project: e.project, state: first, started: now, updated: now)
      if e.helper.isEmpty { merge(&s, e) } else { helperEvent(&s, e, now: now) }
      sessions.insert(s, at: 0)
      return s
    }
    if e.kind == .end { sessions.remove(at: i); return nil }
    var s = sessions.remove(at: i)
    defer { sessions.insert(s, at: 0) }
    s.updated = now
    if !e.helper.isEmpty { helperEvent(&s, e, now: now); return s }
    // A permission prompt notification after the PermissionRequest keeps the pending request.
    if e.kind == .approval && e.request == nil && s.state == .approval { return s }
    if e.kind == .start && s.active { s.started = now; s.steps = 0; s.helpers = []; s.untracked = 0 }
    if !s.active && e.kind != .done && e.kind != .error { s.steps = 0 }   // a new turn after "done" (the session clock runs on)
    if e.kind == .done, let bg = e.background { reconcile(&s, background: bg) }
    s.state = e.kind
    merge(&s, e)
    return s
  }

  /// A sub-agent started, stopped or took a step. Only the helpers change: the session's own state and step stay.
  private func helperEvent(_ s: inout AgentSession, _ e: AgentEvent, now: Date) {
    if !e.project.isEmpty { s.project = e.project }
    let k = s.helpers.firstIndex { $0.id == e.helper }
    switch (e.kind, k) {
    case (.helperStop, let k?): s.helpers.remove(at: k)
    case (.helperStop, nil):
      // A stop we never saw start: one of the background helpers the Stop hook counted. Claude Code's own internal
      // agents (prompt suggestions) stop without a type, so they never count down.
      if s.untracked > 0 && !e.detail.isEmpty { s.untracked -= 1 }
    case (_, let k?): s.helpers[k].seen = now; if s.helpers[k].type.isEmpty { s.helpers[k].type = e.kind == .helperStart ? e.detail : "" }
    case (_, nil):
      guard s.helpers.count < Self.maxHelpers else { return }
      s.helpers.append(AgentHelper(id: e.helper, type: e.kind == .helperStart ? e.detail : "", started: now, seen: now))
    }
  }

  /// The Stop hook lists what still runs in the background: that count is the truth (stops we missed are dropped,
  /// helpers that started before Notchpod listened are counted).
  private func reconcile(_ s: inout AgentSession, background n: Int) {
    if s.helpers.count > n { s.helpers.sort { $0.seen > $1.seen }; s.helpers = Array(s.helpers.prefix(n)); s.helpers.sort { $0.started < $1.started } }
    s.untracked = max(0, n - s.helpers.count)
  }

  private func merge(_ s: inout AgentSession, _ e: AgentEvent) {
    if !e.project.isEmpty { s.project = e.project }
    if !e.terminal.isEmpty { s.terminal = e.terminal }
    if !e.app.isEmpty { s.app = e.app; s.path = e.path }
    s.request = e.kind == .approval ? e.request : nil
    if !e.tool.isEmpty {
      s.repeats = e.kind == .working && e.tool == s.tool ? s.repeats + 1 : 1
      s.tool = e.tool; s.detail = e.detail
      if e.kind == .working { s.steps += 1 }
    }
    else if !e.detail.isEmpty { s.tool = ""; s.detail = e.detail; s.repeats = 0 }
    else if e.kind == .start { s.tool = ""; s.detail = ""; s.repeats = 0 }
  }

  /// The user answered an approval in the island: the session goes back to working.
  public mutating func answered(_ id: String, now: Date) {
    guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
    sessions[i].request = nil; sessions[i].state = .working; sessions[i].updated = now
  }
  public mutating func dismiss(_ id: String) { sessions.removeAll { $0.id == id } }
  public mutating func clearFinished() { sessions.removeAll { !$0.active } }

  /// Drops silent helpers, silent working sessions and old finished ones. Returns true if anything changed.
  @discardableResult public mutating func expire(now: Date) -> Bool {
    let before = sessions
    for i in sessions.indices {
      sessions[i].helpers.removeAll { now.timeIntervalSince($0.seen) >= Self.helperStale }
      if sessions[i].untracked > 0 && now.timeIntervalSince(sessions[i].updated) >= Self.helperStale { sessions[i].untracked = 0 }
    }
    sessions.removeAll { now.timeIntervalSince($0.updated) >= Self.lifetime($0) }
    return sessions != before
  }
  /// A session with helpers may stay quiet longer (a helper can think for a while between steps).
  static func lifetime(_ s: AgentSession) -> TimeInterval { !s.active ? keepFinished : s.helperCount > 0 ? helperStale : staleAfter }
  /// When `expire` next has work: one one-shot task, never a timer.
  public var nextExpiry: Date? {
    sessions.flatMap { s in
      [s.updated.addingTimeInterval(Self.lifetime(s))] + s.helpers.map { $0.seen.addingTimeInterval(Self.helperStale) }
        + (s.untracked > 0 ? [s.updated.addingTimeInterval(Self.helperStale)] : [])
    }.min()
  }

  /// What the closed notch shows: a session needing you first, then the most recent active one, among those whose
  /// state (waiting on helpers counts as working) passes `visible`.
  public func compact(visible: (AgentEventKind) -> Bool) -> AgentSession? {
    let shown = sessions.filter { $0.active && visible($0.displayKind) }
    return shown.first(where: \.attention) ?? shown.first
  }
  public func activeCount(visible: (AgentEventKind) -> Bool) -> Int { sessions.filter { $0.active && visible($0.displayKind) }.count }
}
