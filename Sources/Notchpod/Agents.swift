import AppKit
import NotchpodCore
import SwiftUI

/// Receives agent events from the bundled helper (`Contents/Helpers/notchpod-agent`, run by Claude Code / Codex hooks),
/// validates and rate-limits them (NotchpodCore), keeps the session board and answers approvals.
/// Cost: one distributed-notification observer, only while an agent is connected; nothing runs between events.
@MainActor final class AgentCenter {
  private let app: AppModel
  private let prefs = Prefs.shared
  var onWing: (Wing) -> Void = { _ in }
  var onChange: () -> Void = {}
  private var observer: NSObjectProtocol?
  private var limits: [AgentKind: RateLimiter] = [:]
  private var expiry: Task<Void, Never>?

  init(app: AppModel) { self.app = app }

  /// Starts or stops listening with Settings (called on every agents change).
  func update() {
    if prefs.anyAgentOn, observer == nil {
      observer = DistributedNotificationCenter.default().addObserver(forName: .init(AgentWire.eventName), object: nil, queue: .main) { [weak self] n in
        let raw = n.object as? String   // the helper sends a JSON string as the object (sandbox: no userInfo)
        MainActor.assumeIsolated { if let raw { self?.received(raw) } }
      }
      log.info("agents listening")
    } else if !prefs.anyAgentOn, let o = observer {
      DistributedNotificationCenter.default().removeObserver(o); observer = nil
      app.agents = AgentBoard()
      log.info("agents stopped")
    }
    for s in app.agents.sessions where prefs.agentOn[s.agent] != true || prefs.agentMuted.contains(s.project) { app.agents.dismiss(s.id) }
    refresh()
  }

  func stop() { if let o = observer { DistributedNotificationCenter.default().removeObserver(o) }; observer = nil; expiry?.cancel() }

  /// One event from any local process: untrusted until `AgentWire.decode` accepted it.
  func received(_ raw: String) {
    guard let e = AgentWire.decode(raw) else { log.info("agent event rejected bytes=\(raw.utf8.count, privacy: .public)"); return }
    let skip = { if let r = e.request { self.reply(r, .skip) } }   // the helper then leaves it to the terminal prompt
    guard prefs.agentOn[e.agent] == true else { skip(); return }
    var limit = limits[e.agent] ?? RateLimiter()
    let ok = limit.allow(now: Date()); limits[e.agent] = limit
    guard ok else { skip(); log.info("agent event rate-limited"); return }
    app.agentSeen[e.agent] = Date()
    if prefs.agentVerified[e.agent] != true { prefs.agentVerified[e.agent] = true }
    if e.kind == .test {
      onWing(Wing(symbol: e.agent.symbol, label: e.agent.title, value: "Connected", tint: .green, seconds: 2.5, kind: .agent))
      if let r = e.request { reply(r, .skip) }
      reply(Self.testAck, .wait)   // the test command prints "received"
      return
    }
    guard e.project.isEmpty || !prefs.agentMuted.contains(e.project) else { skip(); return }
    var ev = e
    if let r = e.request {
      // Approvals: tell the helper at once whether to wait for a click here (only Claude Code's reply format is
      // documented; Codex goes to its terminal).
      let here = prefs.agentApprove && e.agent == .claude && !e.detail.isEmpty
      reply(r, here ? .wait : .skip)
      if !here { ev.request = nil }
    }
    let before = app.agents.sessions.first { $0.id == "\(e.agent.rawValue):\(e.session)" }
    guard let s = app.agents.apply(ev, now: Date()) else { refresh(); return }
    // A new state, a new step of the main agent, a new approval, or the last helper finishing after the turn.
    let changed = before?.state != s.state || before?.active != s.active || (e.kind == .working && !e.tool.isEmpty && e.helper.isEmpty)
      || e.kind == .approval && before?.request != s.request
    if changed && prefs.display(s.state).popsUp { pop(s) }
    if changed && prefs.agentSounds, let n = Self.sound[s.state] { NSSound(named: n)?.play() }
    refresh()
  }
  private static let sound: [AgentEventKind: String] = [.approval: "Tink", .input: "Tink", .done: "Glass", .error: "Basso"]
  /// The test command waits for this fixed acknowledgement (a 32-hex id like a request).
  static let testAck = "00000000000000000000000000000000"

  private func pop(_ s: AgentSession) {
    let tint: Wing.Tint = s.attention ? .orange : s.state == .done ? .green : s.state == .error ? .red : .white
    onWing(Wing(symbol: s.agent.symbol, label: s.title, value: Self.status(s), tint: tint, seconds: s.attention ? 6 : 2,
                kind: s.state == .approval ? .agentApproval : .agent))
  }

  /// Short status for the closed notch and pop-ups, in plain words ("Editing a file", "Running tests"), never a file
  /// name or command: those only show in the open island.
  static func status(_ s: AgentSession) -> String {
    s.waitingOnHelpers ? "Waiting · \(s.helperCount) helper\(s.helperCount == 1 ? "" : "s")" : s.status(details: false)
  }

  func refresh() {
    // Only states set to "Beside the notch" stay there (a pop-up leaves nothing behind), and only with the live status on.
    let visible = { (k: AgentEventKind) in Prefs.shared.display(k).staysBeside(liveStatus: Prefs.shared.agentLiveStatus) }
    let live = app.agents.compact(visible: visible), n = app.agents.activeCount(visible: visible)
    if app.agentLive != live { app.agentLive = live }
    if app.agentLiveCount != n { app.agentLiveCount = n }
    onChange()
    expiry?.cancel()
    guard let at = app.agents.nextExpiry else { return }
    expiry = Task { [weak self] in   // one one-shot to the next stale / old session, never a timer
      try? await Task.sleep(for: .seconds(max(1, at.timeIntervalSinceNow)))
      guard !Task.isCancelled, let self else { return }
      self.app.agents.expire(now: Date()); self.refresh()
    }
  }

  // MARK: Actions from the island

  /// allow: true = Approve, false = Deny, nil = answer in the terminal.
  func answer(_ s: AgentSession, allow: Bool?) {
    if let r = s.request { reply(r, allow == nil ? .ask : allow! ? .allow : .deny) }
    app.agents.answered(s.id, now: Date())
    if allow == nil { openTerminal(s) }
    refresh()
  }
  func dismiss(_ s: AgentSession) { if let r = s.request { reply(r, .ask) }; app.agents.dismiss(s.id); refresh() }
  func clearFinished() { app.agents.clearFinished(); refresh() }
  func mute(_ project: String) {
    guard !project.isEmpty, !prefs.agentMuted.contains(project) else { return }
    for s in app.agents.sessions where s.project == project { dismiss(s) }
    prefs.agentMuted.append(project)
  }

  /// Brings the session's app to the front: VS Code / Cursor at the window of the session's folder (their own URL), any
  /// other app as a whole (choosing a Terminal or iTerm tab would need Apple Events to them). Else the first running terminal.
  func openTerminal(_ s: AgentSession) {
    let running = { (id: String) in NSRunningApplication.runningApplications(withBundleIdentifier: id).first }
    if running(s.app) != nil, let url = AgentTerminal.focusURL(app: s.app, path: s.path) { NSWorkspace.shared.open(url); return }
    let ids = [s.app, AgentTerminal.byTermProgram[s.terminal] ?? ""] + AgentTerminal.byTermProgram.values.sorted()
    guard let r = ids.lazy.filter({ !$0.isEmpty }).compactMap(running).first, let u = r.bundleURL else { return }
    NSWorkspace.shared.openApplication(at: u, configuration: .init())   // activates from a background app, unlike activate()
  }

  /// "VS Code", "Terminal", or the app's own name; "" when the session didn't say.
  static func appName(_ s: AgentSession) -> String {
    let id = s.app.isEmpty ? AgentTerminal.byTermProgram[s.terminal] ?? "" : s.app
    if id.isEmpty { return "" }
    if let n = AgentTerminal.names[id] ?? appNames[id] { return n }
    let n = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { FileManager.default.displayName(atPath: $0.path) }
      .map { $0.hasSuffix(".app") ? String($0.dropLast(4)) : $0 } ?? ""
    appNames[id] = n
    return n
  }
  private static var appNames: [String: String] = [:]

  private func reply(_ request: String, _ a: AgentWire.Answer) {
    DistributedNotificationCenter.default().postNotificationName(.init(AgentWire.replyName), object: AgentWire.reply(request, a), userInfo: nil, deliverImmediately: true)
  }

  // MARK: Connect sheet text

  static var helperPath: String { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/notchpod-agent").path }
  static var helperInApplications: Bool { helperPath.hasPrefix("/Applications/") }
  private static var cmd: String { "'\(helperPath)'" }

  static func snippet(_ a: AgentKind) -> String {
    switch a {
    case .claude: return AgentSetup.claudeSnippet(helper: helperPath)
    case .codex:
      let hooks = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "Stop", "SessionEnd"].map {
        "[[hooks.\($0)]]\n[[hooks.\($0).hooks]]\ntype = \"command\"\n\(AgentSetup.codexHookCommand(helper: helperPath))\ntimeout = 5"
      }
      return AgentSetup.codexNotifyLine(helper: helperPath) + "\n\n# Optional, step by step (Codex hooks, if your Codex has them):\n[features]\nhooks = true\n\n" + hooks.joined(separator: "\n\n")
    }
  }
  static func testCommand(_ a: AgentKind) -> String { "\(cmd) test \(a.rawValue)" }
  /// The Claude Code plugin (integrations/claude-code-plugin), from this project's repository marketplace.
  static let pluginCommands = ["/plugin marketplace add msshahs/notchpod", "/plugin install notchpod@notchpod"]
}

// MARK: - Views

/// The agent's glyph with a status dot: pulsing while it works, orange when it needs you, green when done.
struct AgentGlyph: View {
  let agent: AgentKind
  let state: AgentEventKind
  var size: CGFloat = 16
  var body: some View {
    Image(systemName: agent.symbol).font(.system(size: size * 0.82, weight: .semibold)).foregroundStyle(agent == .claude ? Color(hex: 0xF0A07A) : Color(hex: 0xB9C4FF))
      .frame(width: size, height: size)
      .overlay(alignment: .bottomTrailing) {
        PulseDot(color: dotColor, pulsing: state == .working || state == .start).frame(width: size * 0.42, height: size * 0.42).offset(x: size * 0.16, y: size * 0.12)
      }
      .accessibilityHidden(true)
  }
  private var dotColor: Color {
    switch state { case .approval, .input: .orange; case .done: .green; case .error: .red; default: Brand.accent }
  }
}

struct PulseDot: View {
  var color: Color
  var pulsing: Bool
  @Environment(\.demoClock) private var demo
  var body: some View {
    if let demo {
      Circle().fill(color).opacity(pulsing ? 0.45 + 0.55 * abs(cos(demo * 3.2)) : 1)
    } else {
      CAPulse(color: color, pulsing: pulsing)
    }
  }
}

struct CAPulse: NSViewRepresentable {
  var color: Color
  var pulsing: Bool
  func makeNSView(context: Context) -> PulseView { PulseView() }
  func updateNSView(_ v: PulseView, context: Context) { v.dot.backgroundColor = NSColor(color).cgColor; v.set(pulsing: pulsing) }
}

final class PulseView: NSView {
  let dot = CALayer()
  private var pulsing = false
  init() { super.init(frame: .zero); wantsLayer = true; layer?.addSublayer(dot) }
  required init?(coder: NSCoder) { fatalError() }
  override func layout() { super.layout(); dot.frame = bounds; dot.cornerRadius = bounds.width / 2; dot.borderWidth = 1.5; dot.borderColor = NSColor.black.cgColor }
  func set(pulsing p: Bool) {
    guard p != pulsing else { return }
    pulsing = p
    dot.removeAnimation(forKey: "pulse")
    guard p else { return }
    let a = CABasicAnimation(keyPath: "opacity")
    a.fromValue = 1; a.toValue = 0.3; a.duration = 0.8; a.autoreverses = true
    a.repeatCount = .infinity   // energy-ok: render-server loop, only while an agent works and the island shows it
    a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    a.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 20)
    dot.add(a, forKey: "pulse")
  }
}

/// The open island's agents card: one row per session (several at once), newest first.
struct AgentsWidget: View {
  let app: AppModel
  let actions: Actions
  var solo = false
  @Environment(\.islandOpen) private var open
  @Environment(\.demoClock) private var demo
  var body: some View {
    // Sessions that need you first (their buttons must be in view), then the most recent.
    let sessions = app.agents.sessions.filter(\.attention) + app.agents.sessions.filter { !$0.attention }
    if sessions.isEmpty && !Prefs.shared.anyAgentOn {
      Offer(symbol: "sparkles", title: "AI agents", text: "Follow Claude Code and Codex sessions here.", button: "Connect…") { actions.settings(.agents) }
    } else {
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Label("Agents", systemImage: "sparkles").font(.system(size: 12, weight: .semibold))
          Spacer()
          if sessions.contains(where: { !$0.active }) {
            Button("Clear") { actions.agentClear() }.buttonStyle(.plain).font(.system(size: 10, weight: .semibold))
              .padding(.horizontal, 7).frame(height: 18).background(Capsule().fill(.white.opacity(0.1)))
          }
        }
        .foregroundStyle(Brand.islandSecondary)
        if sessions.isEmpty {
          Text("No sessions yet. Start Claude Code or Codex in a terminal.").font(.system(size: 11)).foregroundStyle(Brand.islandSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if open && demo == nil && sessions.contains(where: \.active) {
          TimelineView(.periodic(from: .now, by: 1)) { ctx in list(sessions, now: ctx.date) }   // energy-ok: elapsed clocks, only while open with a session at work
        } else {
          list(sessions, now: app.clock())
        }
      }
    }
  }
  private func list(_ s: [AgentSession], now: Date) -> some View {
    ScrollView(.vertical) {
      LazyVStack(spacing: 6) { ForEach(s) { AgentRow(s: $0, now: now, actions: actions, wide: solo) } }
    }
    .scrollIndicators(.automatic)
  }
}

struct AgentRow: View {
  let s: AgentSession
  let now: Date
  let actions: Actions
  var wide = false
  var body: some View {
    let p = Prefs.shared
    VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 7) {
        AgentGlyph(agent: s.agent, state: s.displayKind, size: 17)
        // "Claude Code · VS Code — notchpod": which app and window the session lives in; the project never truncates first.
        let place = Text([s.agent.title, AgentCenter.appName(s)].filter { !$0.isEmpty }.joined(separator: " · ") + " — ").foregroundStyle(Brand.islandSecondary)
        Text("\(place)\(s.title)").font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.head)
        Text(s.waitingOnHelpers ? "Waiting" : s.state.status).font(.system(size: 9.5, weight: .bold))
          .foregroundStyle(s.attention ? Color.black : .white).padding(.horizontal, 6).frame(height: 15)
          .background(Capsule().fill(s.attention ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.white.opacity(0.12))))
        Spacer(minLength: 4)
        Text(Self.elapsed((s.active ? now : s.updated).timeIntervalSince(s.started))).font(.system(size: 10.5, weight: .medium).monospacedDigit())
          .foregroundStyle(Brand.islandSecondary)
      }
      Text(line(details: p.agentDetails)).font(.system(size: 11)).foregroundStyle(Brand.islandSecondary).lineLimit(1).truncationMode(.middle)
      if let h = s.helpersText {
        Label(h + (s.helpersSince.map { " · " + Self.elapsed(now.timeIntervalSince($0)) } ?? ""), systemImage: "person.2.fill")
          .font(.system(size: 10.5, weight: .medium).monospacedDigit()).foregroundStyle(Brand.accent).lineLimit(1)
      }
      if s.state == .approval || s.state == .input { buttons(p) }
    }
    .padding(8)
    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(s.attention ? 0.10 : 0.05)))
    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(s.state == .approval ? Color.orange.opacity(0.6) : .clear, lineWidth: 1))
    .opacity(s.active ? 1 : 0.7)
    .contextMenu {
      if !s.project.isEmpty { Button("Mute “\(s.project)”") { actions.agentMute(s.project) } }
      Button("Open Terminal") { actions.agentAnswer(s, nil) }
      Button("Dismiss") { actions.agentDismiss(s) }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("\(s.agent.title), \(AgentCenter.appName(s)), \(s.title), \(s.state.status)")
  }

  /// The step line. File names and commands only with "Show file names and commands", except for an approval:
  /// you always see what you approve (and only in the open island).
  private func line(details: Bool) -> String {
    let d = s.detail == "Thinking" ? "" : s.detail
    switch s.state {
    case .approval: return d.isEmpty ? "Wants to use \(s.tool.isEmpty ? "a tool" : s.tool)" : "\(s.tool): \(d)"
    case .input: return "Waiting for your reply"
    case .done: return s.waitingOnHelpers ? "Turn finished · waiting for you" : "Finished" + (s.steps > 0 ? " · \(s.steps) steps" : "")
    case .start: return "Session started"
    default: return s.status(details: details)
    }
  }

  @ViewBuilder private func buttons(_ p: Prefs) -> some View {
    HStack(spacing: 6) {
      // Approve only for a request the helper is waiting on and whose command is shown (never blind).
      if s.state == .approval && s.request != nil {
        pill("Approve", prominent: true) { actions.agentAnswer(s, true) }
        pill("Deny") { actions.agentAnswer(s, false) }
        pill("Terminal") { actions.agentAnswer(s, nil) }
      } else {
        pill("Open Terminal", prominent: true) { actions.agentAnswer(s, nil) }
        Text(s.state == .approval ? "Answer in the terminal" : "").font(.system(size: 10)).foregroundStyle(Brand.islandSecondary)
      }
    }
  }
  private func pill(_ t: String, prominent: Bool = false, _ a: @escaping () -> Void) -> some View {
    Button(action: a) {
      Text(t).font(.system(size: 11, weight: .semibold)).padding(.horizontal, 10).frame(height: 22)
        .foregroundStyle(prominent ? Brand.onAccent : .white)
        .background(Capsule().fill(prominent ? AnyShapeStyle(Brand.accent) : AnyShapeStyle(.white.opacity(0.12))))
    }
    .buttonStyle(PressStyle())
  }

  static func elapsed(_ t: TimeInterval) -> String {
    let s = max(0, Int(t)); return s < 3600 ? String(format: "%d:%02d", s / 60, s % 60) : String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
  }
}

// MARK: - Settings › Agents

struct AgentsPane: View {
  let app: AppDelegate
  @Bindable var prefs = Prefs.shared
  @State private var connecting: AgentKind?
  @State private var note: String?
  var body: some View {
    Form {
      Section {
        HStack(spacing: 12) {
          Image(systemName: "lock.shield.fill").font(.system(size: 24)).foregroundStyle(.green)
          VStack(alignment: .leading, spacing: 2) {
            Text("Off until you connect an agent. Nothing leaves your Mac.").font(.system(size: 13, weight: .semibold))
            Text("Connect adds a few hooks to your agent's settings (a backup is saved first). They run a small helper inside Notchpod that tells the island what the session is doing. Notchpod never reads your prompts or code.")
              .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          }
        }
        .padding(.vertical, 4)
      }
      Section("Coding agents") {
        ForEach(AgentKind.allCases) { a in
          HStack(spacing: 10) {
            SquircleIcon(symbol: a.symbol, colors: a == .claude ? [Color(hex: 0xF0A07A), Color(hex: 0xC8643C)] : [Color(hex: 0x9AA6FF), Color(hex: 0x4F5BD5)], size: 26)
            VStack(alignment: .leading, spacing: 1) { Text(a.title); Text(status(a)).font(.caption).foregroundStyle(prefs.agentVerified[a] == true && prefs.agentOn[a] == true ? .green : .secondary) }
            Spacer()
            if prefs.agentOn[a] == true {
              Button("Setup…") { connecting = a }
              Button("Disconnect") { note = AgentFiles.disconnect(a)?.text; prefs.agentOn[a] = false }
            } else {
              Button("Connect…") { prefs.agentOn[a] = true; if prefs.layout.canAdd && !prefs.layout.contains(.agents) { prefs.layout.add(.agents) }; connecting = a }
                .buttonStyle(.borderedProminent)
            }
          }
        }
        if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
        if prefs.anyAgentOn && !prefs.layout.contains(.agents) {
          HStack { Text("The Agents widget isn't in your island, so Approve / Deny can't show.").font(.caption).foregroundStyle(.orange); Spacer()
            Button("Add to Layout") { prefs.layout.add(.agents) }.disabled(!prefs.layout.canAdd) }
        }
      }
      Section {
        Text("Prefer a plugin? Run these two commands in Claude Code, then restart it. Use the plugin or Connect, not both.")
          .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        CopyField(code: AgentCenter.pluginCommands[0])
        CopyField(code: AgentCenter.pluginCommands[1])
        if prefs.agentOn[.claude] != true {
          Button("Turn On Claude Code") { prefs.agentOn[.claude] = true; if prefs.layout.canAdd && !prefs.layout.contains(.agents) { prefs.layout.add(.agents) } }
        }
      } header: { Text("For Claude Code users") }
      Section {
        Row(title: "Show a live status beside the notch while an agent works", info: "A small strip next to the notch (“Editing a file”, “Waiting · 2 helpers”) for every state set to Beside the notch. Off: only pop-ups.") {
          Toggle("", isOn: $prefs.agentLiveStatus).labelsHidden().toggleStyle(PodSwitch())
        }
        ForEach(AgentEventKind.configurable) { k in
          Row(title: k.title, info: info(k)) {
            Picker("", selection: Binding(get: { prefs.display(k) }, set: { prefs.agentDisplay[k] = $0 })) {
              ForEach(AgentDisplay.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
          }
        }
      } header: { Text("When something happens") } footer: {
        VStack(alignment: .leading, spacing: 2) {
          ForEach(AgentDisplay.allCases, id: \.self) { Text($0.explanation) }
          if !prefs.agentLiveStatus { Text("The live status is off, so Beside the notch shows nothing.").foregroundStyle(.orange) }
        }
        .font(.caption)
      }.disabled(!prefs.anyAgentOn)
      Section("Options") {
        Row(title: "Answer approvals in the island", info: "When Claude Code asks to run something, the Agents widget shows the exact command with Approve, Deny and Terminal. Claude Code's own prompt stays open in the terminal too: whichever you answer first wins. No answer in 2 minutes: the terminal prompt decides. Codex approvals always go to the terminal (its hook reply isn't documented).") {
          Toggle("", isOn: $prefs.agentApprove).labelsHidden().toggleStyle(PodSwitch())
        }
        Row(title: "Show file names and commands", info: "Off: the island says “Editing” or “Running”, never what. Approvals always show the command, but only in the open island. Handy off while you share your screen.") {
          Toggle("", isOn: $prefs.agentDetails).labelsHidden().toggleStyle(PodSwitch())
        }
        Row(title: "Play a sound", info: "A soft system sound when a session needs you or finishes.") {
          Toggle("", isOn: $prefs.agentSounds).labelsHidden().toggleStyle(PodSwitch())
        }
      }.disabled(!prefs.anyAgentOn)
      Section {
        if prefs.agentMuted.isEmpty { Text("None. Right-click a session in the island › Mute.").foregroundStyle(.secondary) }
        ForEach(prefs.agentMuted, id: \.self) { p in
          HStack { Text(p); Spacer(); Button { prefs.agentMuted.removeAll { $0 == p } } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain).accessibilityLabel("Unmute \(p)") }
        }
      } header: { Text("Muted projects") }
    }
    .sheet(item: $connecting) { a in ConnectSheet(agent: a, app: app.model) { connecting = nil } }
  }
  private func status(_ a: AgentKind) -> String {
    guard prefs.agentOn[a] == true else { return "Not connected" }
    if let t = app.model.agentSeen[a] { return "Connected · last event \(t.formatted(date: .omitted, time: .shortened))" }
    return prefs.agentVerified[a] == true ? "Connected" : "Waiting for the first event"
  }
  private func info(_ k: AgentEventKind) -> String {
    switch k {
    case .start: "A new session (Claude Code: SessionStart)."
    case .working: "Each step: thinking, reading, editing, running a command. Also while helpers (sub-agents) keep working after the turn."
    case .approval: "The agent wants to run something and asks first."
    case .input: "The agent is waiting for your reply."
    case .done: "The agent finished its turn."
    case .error: "The turn stopped with an error."
    default: ""
    }
  }
}

/// "Connect Claude Code": one click adds Notchpod's entries to the agent's config file (the user allows its folder
/// once), then a test event turns the check green. Advanced keeps the paste-it-yourself snippet and test command.
struct ConnectSheet: View {
  let agent: AgentKind
  let app: AppModel
  let done: () -> Void
  @State private var outcome: AgentFiles.Outcome?
  @State private var advanced = false
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 10) {
        SquircleIcon(symbol: agent.symbol, colors: agent == .claude ? [Color(hex: 0xF0A07A), Color(hex: 0xC8643C)] : [Color(hex: 0x9AA6FF), Color(hex: 0x4F5BD5)], size: 36)
        VStack(alignment: .leading, spacing: 2) {
          Text("Connect \(agent.title)").font(.system(size: 17, weight: .bold))
          Text("Notchpod adds its status hooks to \(AgentFiles.display(agent)). A backup is saved first.").font(.system(size: 12)).foregroundStyle(.secondary)
        }
      }
      HStack(spacing: 10) {
        Button { run() } label: { Text(outcome?.ok == true ? "Connect Again" : "Connect").frame(minWidth: 90) }
          .buttonStyle(.borderedProminent).controlSize(.large)
        Text("macOS asks you to allow the \(AgentFiles.folderName(agent)) folder once. Click Allow.").font(.system(size: 12)).foregroundStyle(.secondary)
      }
      if let o = outcome, !o.text.isEmpty {
        Label(o.text, systemImage: o.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
          .font(.system(size: 12)).foregroundStyle(o.ok ? Color.primary : Color.orange).fixedSize(horizontal: false, vertical: true)
        if o.notifyTaken != nil {
          HStack(spacing: 8) {
            Button("Keep Both") { outcome = AgentFiles.connect(agent, chain: true) }
            Text("Notchpod runs first, then your program, with the same details.").font(.caption).foregroundStyle(.secondary)
          }
        }
      }
      HStack(spacing: 8) {
        let seen = app.agentSeen[agent] != nil
        Image(systemName: seen ? "checkmark.circle.fill" : "clock").foregroundStyle(seen ? .green : .secondary)
        Text(seen ? "Connected. Notchpod received an event from \(agent.title)." : "Waiting for the first event…")
          .font(.system(size: 12, weight: .semibold))
      }
      if !AgentCenter.helperInApplications {
        Text("Tip: move Notchpod to Applications. If you move it later, Notchpod updates the path the next time it opens.").font(.caption).foregroundStyle(.secondary)
      }
      DisclosureGroup("Advanced: add it yourself", isExpanded: $advanced) {
        VStack(alignment: .leading, spacing: 12) {
          step(1, agent == .claude ? "Add these hooks to ~/.claude/settings.json (merge into an existing \"hooks\" block if you have one):"
                                   : "Add this to ~/.codex/config.toml (replace an existing notify line; Codex allows one):", AgentCenter.snippet(agent), height: 130)
          step(2, "Run this in Terminal to send a test event:", AgentCenter.testCommand(agent), height: 34)
          Text(agent == .claude ? "Add --private after “claude” to never send file names or commands; approvals then stay in the terminal."
                                : "notify tells Notchpod when a turn finishes. The optional hooks show each step; their fields aren't documented by OpenAI yet, so steps may stay generic.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 6)
      }
      .font(.system(size: 12.5))
      HStack { Spacer(); Button("Done", action: done).keyboardShortcut(.defaultAction) }
    }
    .padding(22)
    .frame(width: 620)
  }
  private func run() {
    let o = AgentFiles.connect(agent)
    outcome = o
    if o.advanced { advanced = true }
  }
  private func step(_ n: Int, _ text: String, _ code: String, height: CGFloat) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text("\(n). \(text)").font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
      CopyField(code: code, height: height)
    }
  }
}

/// Monospaced text with a Copy button.
struct CopyField: View {
  let code: String
  var height: CGFloat = 34
  @State private var copied = false
  private var text: some View { Text(code).font(.system(size: 11, design: .monospaced)).textSelection(.enabled) }
  var body: some View {
    HStack(alignment: .top, spacing: 8) {
      Group {
        if height > 34 {
          ScrollView([.vertical, .horizontal]) { text.padding(8) }
        } else {
          text.lineLimit(1).truncationMode(.middle).padding(.horizontal, 8)   // one line: Copy takes all of it
        }
      }
      .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .leading)
      .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
      Button(copied ? "Copied" : "Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(code, forType: .string); copied = true }
    }
  }
}
