import Foundation
import NotchpodCore

// notchpod-agent — what Claude Code / Codex hooks run (Notchpod.app/Contents/Helpers/notchpod-agent).
//   notchpod-agent claude            hook JSON on stdin (Claude Code; Codex hooks use the same fields: `codex`)
//   notchpod-agent codex '{json}'    Codex `notify` (one JSON argument)
//   notchpod-agent test [claude|codex]   sends a sample event; says whether Notchpod received it
//   --private                        never send file names or commands (approvals then stay in the terminal)
// Prints nothing and exits 0 for every hook, so it can never break or slow a session: if Notchpod isn't running the
// event is simply lost. Only a PermissionRequest prints something: Notchpod's Approve / Deny, after the user clicked.
// Sandboxed (App Sandbox only): it reads stdin/argv and two environment variables (the app the session runs in),
// posts one distributed notification, waits for a reply.

final class Replies: @unchecked Sendable {   // touched on the main thread only (observer queue .main + RunLoop.main)
  var last: [String: AgentWire.Answer] = [:]
}
let replies = Replies()
let center = DistributedNotificationCenter.default()
let args = Array(CommandLine.arguments.dropFirst())
let words = args.filter { !$0.hasPrefix("--") }
let details = !args.contains("--private")
let env = ProcessInfo.processInfo.environment
let term = AgentWire.clean(env["TERM_PROGRAM"] ?? "", max: AgentWire.maxTerminal)
let app = AgentTerminal.app(environment: env)   // the terminal / editor the session runs in (bundle id only)

let observer = center.addObserver(forName: .init(AgentWire.replyName), object: nil, queue: .main) { n in
  if let s = n.object as? String, let r = AgentWire.parseReply(s) { replies.last[r.request] = r.answer }
}

func post(_ e: AgentEvent) {
  center.postNotificationName(.init(AgentWire.eventName), object: AgentWire.encode(e), userInfo: nil, deliverImmediately: true)
}

/// Runs the run loop until Notchpod answers `request` with one of `wanted`, or `seconds` pass.
func wait(_ request: String, for wanted: Set<AgentWire.Answer>, seconds: Double) -> AgentWire.Answer? {
  let end = Date().addingTimeInterval(seconds)
  while Date() < end {
    if let a = replies.last[request], wanted.contains(a) { return a }
    RunLoop.main.run(mode: .default, before: min(end, Date().addingTimeInterval(0.2)))
  }
  return replies.last[request].flatMap { wanted.contains($0) ? $0 : nil }
}

func randomRequest() -> String {
  var g = SystemRandomNumberGenerator()
  return (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &g)) }.joined()
}

/// stdin, at most 8 MB kept (a Write tool's payload carries the whole file); always read to the end.
func readStdin() -> Data? {
  guard isatty(0) == 0 else { return nil }
  var data = Data()
  while true {
    let chunk = FileHandle.standardInput.availableData
    if chunk.isEmpty { break }
    if data.count < 8 << 20 { data.append(chunk) }
  }
  return data
}

func usage() -> Never {
  print("""
    notchpod-agent: tells Notchpod what your AI agent is doing (local only).
      notchpod-agent test claude     send a sample event (Notchpod › Settings › AI Agents must be connected)
      notchpod-agent claude          for Claude Code hooks (reads the hook's JSON on stdin)
      notchpod-agent codex           for Codex (notify argument or hooks on stdin)
      --private                      never send file names or commands
    """)
  exit(0)
}

guard let cmd = words.first else { usage() }
switch cmd {
case "test":
  let agent = AgentKind(rawValue: words.dropFirst().first ?? "claude") ?? .claude
  post(AgentEvent(agent: agent, kind: .test, session: "test", project: "Test from Terminal", terminal: term, app: app))
  if wait(String(repeating: "0", count: 32), for: [.wait], seconds: 1.5) != nil {
    print("Notchpod received the test event from \(agent.title). Look at the notch.")
    exit(0)
  }
  print("Notchpod didn't answer. Is it running, and is \(agent.title) connected in Settings › AI Agents?")
  exit(1)

case "claude", "codex":
  let agent = AgentKind(rawValue: cmd)!
  var event: AgentEvent?, cwd: String?
  if agent == .codex, let json = words.dropFirst().first(where: { $0.hasPrefix("{") }) {
    let n = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
    event = n.flatMap { AgentHook.event(codexNotify: $0, terminal: term) }
    cwd = n?["cwd"] as? String
  } else if let data = readStdin(), let h = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
    cwd = h["cwd"] as? String
    // Approvals round-trip only for Claude Code (its reply format is documented) and only with details.
    let req = agent == .claude && details && h["hook_event_name"] as? String == "PermissionRequest" ? randomRequest() : nil
    event = AgentHook.event(agent: agent, hook: h, details: details, request: req, terminal: term)
  }
  guard var event else { exit(0) }
  event.app = app; event.path = AgentTerminal.path(app: app, cwd: cwd, details: details)
  post(event)
  guard let req = event.request else { RunLoop.main.run(until: Date().addingTimeInterval(0.05)); exit(0) }   // let the post leave
  // Notchpod says at once whether it shows Approve / Deny; otherwise (not running, approvals off) the terminal decides.
  guard wait(req, for: [.wait, .skip], seconds: 0.6) == .wait else { exit(0) }
  switch wait(req, for: [.allow, .deny, .ask], seconds: 120) {
  case .allow: print(AgentHook.permissionOutput(allow: true))
  case .deny: print(AgentHook.permissionOutput(allow: false))
  default: break   // "Terminal" or no answer: Claude Code's own prompt decides
  }
  exit(0)

default:
  usage()
}
