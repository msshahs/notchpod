import AppKit
import NotchpodCore

/// One-click Connect: the user allows the agent's folder once (NSOpenPanel, kept as an app-scoped bookmark), then
/// Notchpod adds or removes its own entries in the agent's config file (NotchpodCore `AgentSetup`, `AgentConfigFile`):
/// back up first, re-read if the file changed meanwhile, write atomically. Nothing else in the file changes.
@MainActor enum AgentFiles {
  struct Outcome {
    var ok: Bool
    var text: String
    var advanced = false          // show the paste-it-yourself path
    var notifyTaken: [String]?    // Codex already has a notify program
  }

  static func folderName(_ a: AgentKind) -> String { a == .claude ? ".claude" : ".codex" }
  static func fileName(_ a: AgentKind) -> String { a == .claude ? "settings.json" : "config.toml" }
  static func display(_ a: AgentKind) -> String { "~/\(folderName(a))/\(fileName(a))" }
  private static func key(_ a: AgentKind) -> String { "agent.\(a.rawValue).folder" }
  static func granted(_ a: AgentKind) -> Bool { UserDefaults.standard.data(forKey: key(a)) != nil }

  static func connect(_ a: AgentKind, chain: Bool = false) -> Outcome {
    guard let folder = folder(a, ask: true) else { return Outcome(ok: false, text: "") }
    defer { folder.stopAccessingSecurityScopedResource() }
    let helper = AgentCenter.helperPath
    let r = edit(a, in: folder) { t throws(AgentSetup.Failure) in
      a == .claude ? try AgentSetup.claudeConnect(t, helper: helper) : try AgentSetup.codexConnect(t, helper: helper, chain: chain)
    }
    switch r {
    case .failed(let f): return failed(a, f)
    case .unchanged: sendTest(a); return Outcome(ok: true, text: "Already set up in \(display(a)).")
    case .written(let backup):
      sendTest(a)
      let what = a == .claude ? "Added Notchpod's hooks to \(display(a))."
        : chain ? "Added Notchpod to the notify line in \(display(a)), before your own program." : "Added a notify line to \(display(a))."
      return Outcome(ok: true, text: what + " Nothing else changed." + (backup.map { " Backup: \($0)." } ?? ""))
    }
  }

  /// Removes exactly our entries (backups stay). Without a folder grant there is nothing to remove here.
  static func disconnect(_ a: AgentKind) -> Outcome? {
    guard granted(a), let folder = folder(a, ask: false) else { return nil }
    defer { folder.stopAccessingSecurityScopedResource() }
    let r = edit(a, in: folder) { t throws(AgentSetup.Failure) in
      guard let t else { return nil }
      return a == .claude ? try AgentSetup.claudeDisconnect(t).text : try AgentSetup.codexDisconnect(t).text
    }
    if case .failed(let f) = r { return failed(a, f) }
    if case .unchanged = r { return Outcome(ok: true, text: "No Notchpod entries were left in \(display(a)).") }
    return Outcome(ok: true, text: "Removed Notchpod's entries from \(display(a)).")
  }

  /// At launch: if the app moved, points our entries at this copy's helper (only ours, only if they exist), then keeps
  /// only the newest backups of ours. Debug builds (measurement runs) never repoint: switching between a debug and a
  /// release copy rewrote the file on every launch.
  static func refreshPaths() {
    for a in AgentKind.allCases where Prefs.shared.agentOn[a] == true && granted(a) {
      guard let folder = folder(a, ask: false) else { continue }
      defer { folder.stopAccessingSecurityScopedResource() }
      #if !DEBUG
      let helper = AgentCenter.helperPath
      _ = edit(a, in: folder) { t in
        guard let t else { return nil }
        return a == .claude ? AgentSetup.claudeRefresh(t, helper: helper) : AgentSetup.codexRefresh(t, helper: helper)
      }
      #endif
      let gone = AgentConfigFile.pruneBackups(of: file(a, in: folder))
      if gone > 0 { log.info("agent config backups removed=\(gone, privacy: .public)") }
    }
  }

  /// True when the config file has our entries (to tell "connected by Connect" from "pasted by hand").
  static func hasEntries(_ a: AgentKind) -> Bool {
    guard granted(a), let folder = folder(a, ask: false) else { return false }
    defer { folder.stopAccessingSecurityScopedResource() }
    guard let t = try? String(contentsOf: file(a, in: folder), encoding: .utf8) else { return false }
    return a == .claude ? !AgentSetup.claudeCommands(t).isEmpty : AgentSetup.codexConnected(t)
  }

  // MARK: Private

  private static func failed(_ a: AgentKind, _ f: AgentSetup.Failure?) -> Outcome {
    switch f {
    case .invalid?:
      return Outcome(ok: false, text: "\(display(a)) isn't valid \(a == .claude ? "JSON" : "TOML") Notchpod can edit safely, so it wasn't changed. Fix the file, or add the entries yourself (Advanced).", advanced: true)
    case .notifyTaken(let v)?:
      return Outcome(ok: false, text: "Codex already runs another program when a turn finishes: \(v.joined(separator: " ")). Codex allows one notify line.", notifyTaken: v)
    case nil:
      return Outcome(ok: false, text: "Notchpod couldn't read or write \(display(a)). Add the entries yourself (Advanced).", advanced: true)
    }
  }

  typealias Edit = AgentConfigFile.Result

  /// Applies `change` to the file's text (NotchpodCore `AgentConfigFile`: no write and no backup when nothing changes).
  private static func edit(_ a: AgentKind, in folder: URL, _ change: (String?) throws(AgentSetup.Failure) -> String?) -> Edit {
    let r = AgentConfigFile.apply(to: file(a, in: folder), change)
    switch r {
    case .written: log.info("agent config updated")
    case .failed(nil): log.error("agent config read or write failed")
    default: break
    }
    return r
  }

  private static func file(_ a: AgentKind, in folder: URL) -> URL {
    folder.appendingPathComponent(fileName(a)).resolvingSymlinksInPath()   // a linked dotfile: edit its target
  }

  /// The allowed folder, accessing; asks (pre-pointed at it) when there is no grant or it no longer resolves.
  private static func folder(_ a: AgentKind, ask: Bool) -> URL? {
    if let data = UserDefaults.standard.data(forKey: key(a)) {
      var stale = false
      if let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], bookmarkDataIsStale: &stale),
         url.startAccessingSecurityScopedResource() {
        if stale, let fresh = try? url.bookmarkData(options: [.withSecurityScope]) { UserDefaults.standard.set(fresh, forKey: key(a)) }
        return url
      }
      UserDefaults.standard.removeObject(forKey: key(a))   // stale for good: ask again
    }
    guard ask else { return nil }
    let open = NSOpenPanel()
    open.directoryURL = URL(fileURLWithPath: realHome).appendingPathComponent(folderName(a))
    open.canChooseDirectories = true; open.canChooseFiles = false; open.allowsMultipleSelection = false
    open.showsHiddenFiles = true; open.canCreateDirectories = false
    open.prompt = "Allow"
    open.message = "Allow Notchpod to add its status hooks to \(a.title)'s settings. Choose the \(folderName(a)) folder (it's already selected) and click Allow."
    NSApp.activate()
    while open.runModal() == .OK, let url = open.url {
      guard url.lastPathComponent == folderName(a) else {
        open.message = "That isn't the \(folderName(a)) folder. Choose \(folderName(a)) in your home folder (start \(a.title) once if it isn't there)."
        continue
      }
      guard let data = try? url.bookmarkData(options: [.withSecurityScope]) else { return nil }
      UserDefaults.standard.set(data, forKey: key(a))
      return url.startAccessingSecurityScopedResource() ? url : nil
    }
    return nil
  }

  /// The same test event the helper's `test` command sends, so the sheet turns green when Notchpod is listening.
  private static func sendTest(_ a: AgentKind) {
    let e = AgentEvent(agent: a, kind: .test, session: "test", project: "Connect")
    DistributedNotificationCenter.default().postNotificationName(.init(AgentWire.eventName), object: AgentWire.encode(e), userInfo: nil, deliverImmediately: true)
  }

  /// The real home folder (the sandbox's NSHomeDirectory is the container).
  private static var realHome: String { getpwuid(getuid()).flatMap { String(validatingCString: $0.pointee.pw_dir) } ?? NSHomeDirectory() }
}
