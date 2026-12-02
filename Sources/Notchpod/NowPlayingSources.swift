import AppKit
import NotchpodCore

#if WEBSITE
// MARK: Website build: system-wide Now Playing through mediaremote-adapter

/// Website build only (website-only: the App Store bundle has no adapter, so `available` is false there).
/// mediaremote-adapter (BSD-3-Clause, Jonas van den Berg, vendored in Vendor/mediaremote-adapter, see THIRD_PARTY.md)
/// is a Perl script plus a small framework that `/usr/bin/perl` (which macOS lets read Now Playing) loads to stream
/// what macOS shows in Control Centre's Now Playing: any app, browsers and YouTube Music included. It is event-driven:
/// the child process sleeps until macOS posts a change and then prints one JSON line. Runs sandboxed (it inherits
/// our sandbox), no network.
@MainActor final class NowPlayingAdapter {
  struct Update {
    var bundleID: String?, title: String?, artist: String?, playing = false
    var duration: Double?, elapsed: Double?, artwork: NSImage?
  }
  var onUpdate: (Update) -> Void = { _ in }
  private var process: Process?
  private var buffer = Data()
  private var state: [String: Any] = [:]
  private(set) var running = false

  /// The script and framework ship inside the website build only.
  static var available: Bool { paths != nil }
  private static var paths: (script: String, framework: String)? {
    guard let r = Bundle.main.resourceURL else { return nil }
    let s = r.appendingPathComponent("mediaremote-adapter.pl").path, f = r.appendingPathComponent("MediaRemoteAdapter.framework").path
    return FileManager.default.fileExists(atPath: s) && FileManager.default.fileExists(atPath: f) ? (s, f) : nil
  }

  func start() {
    guard !running, let p = Self.paths else { return }
    let proc = Process()   // energy-ok: website-only: one event-driven child for the app's life (sleeps until macOS posts a change)
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
    proc.arguments = [p.script, p.framework, "stream", "--debounce=150"]
    let out = Pipe()
    proc.standardOutput = out
    proc.standardError = FileHandle.nullDevice
    out.fileHandleForReading.readabilityHandler = { [weak self] h in
      let d = h.availableData
      Task { @MainActor in self?.received(d) }
    }
    proc.terminationHandler = { [weak self] _ in Task { @MainActor in self?.running = false } }
    do { try proc.run(); process = proc; running = true; log.info("now playing adapter started") }
    catch { log.error("now playing adapter failed: \(error.localizedDescription, privacy: .public)") }
  }

  func stop() { process?.terminate(); process = nil; running = false }

  /// MRCommand ids: 2 toggle play/pause, 4 next, 5 previous. One short-lived child per press.
  func send(_ c: MusicController.Command) {
    let id = switch c { case .playPause: "2"; case .next: "4"; case .previous: "5" }
    run(["send", id])
  }

  /// Jumps to `seconds` in whatever plays (the adapter's `seek` takes microseconds). One child per release.
  func seek(_ seconds: Double) { run(["seek", String(Int((max(0, seconds) * 1_000_000).rounded()))]) }

  private func run(_ args: [String]) {
    guard let p = Self.paths else { return }
    let proc = Process()   // energy-ok: website-only: one short child per button press or seek
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
    proc.arguments = [p.script, p.framework] + args
    proc.standardOutput = FileHandle.nullDevice; proc.standardError = FileHandle.nullDevice
    try? proc.run()
  }

  private func received(_ d: Data) {
    guard !d.isEmpty else { return }
    buffer.append(d)
    while let nl = buffer.firstIndex(of: 0x0A) {
      let line = buffer[buffer.startIndex..<nl]
      buffer.removeSubrange(buffer.startIndex...nl)
      guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
            let payload = obj["payload"] as? [String: Any] else { continue }
      if (obj["diff"] as? Bool) == true {
        for (k, v) in payload { if v is NSNull { state.removeValue(forKey: k) } else { state[k] = v } }
      } else {
        state = payload
      }
      var u = Update()
      u.bundleID = (state["parentApplicationBundleIdentifier"] as? String) ?? (state["bundleIdentifier"] as? String)
      u.title = state["title"] as? String
      u.artist = state["artist"] as? String
      u.playing = (state["playing"] as? Bool) ?? false
      u.duration = state["duration"] as? Double
      if let e = state["elapsedTime"] as? Double {
        // elapsedTime was true at `timestamp`; move it to now while playing.
        let ts = (state["timestamp"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
        u.elapsed = u.playing && ts != nil ? e + Date().timeIntervalSince(ts!) : e
      }
      if payload["artworkData"] != nil, let b64 = state["artworkData"] as? String, let data = Data(base64Encoded: b64) {
        u.artwork = NSImage(data: data)
      }
      onUpdate(u)
    }
  }
}
#else
/// App Store build: the adapter isn't compiled in (it loads a private framework), so Music, Spotify and Browser music
/// below are the only sources.
@MainActor final class NowPlayingAdapter {
  struct Update {
    var bundleID: String?, title: String?, artist: String?, playing = false
    var duration: Double?, elapsed: Double?, artwork: NSImage?
  }
  var onUpdate: (Update) -> Void = { _ in }
  let running = false
  static let available = false
  func start() {}
  func stop() {}
  func send(_ c: MusicController.Command) {}
  func seek(_ seconds: Double) {}
}
#endif

// MARK: App Store build: YouTube / YouTube Music tabs in Safari and Chrome (opt-in)

/// Reads the title of a YouTube or YouTube Music tab over Apple Events (`temporary-exception.apple-events` for Safari
/// and Chrome only; macOS asks once per browser when the user turns "Browser music" on). Titles only: no page script,
/// so the play state is unknown (shown as "in a tab") and there are no play/pause controls; "Show in Chrome" brings
/// the tab to the front. Energy: no timer unless a supported browser runs AND has a YouTube tab; then one check every
/// `BrowserWatch.interval` s, stopped as soon as the tab or the browser is gone. Otherwise checks happen only on
/// events that already wake us: a browser launching, quitting or coming to the front, the island opening.
@MainActor final class BrowserMusic {
  static let browsers = ["com.apple.Safari", "com.google.Chrome"]
  private unowned let music: MusicController
  private var observers: [NSObjectProtocol] = []
  private var next: Task<Void, Never>?
  private var tab: (bundle: String, window: Int, index: Int)?
  private(set) var checks = 0
  init(music: MusicController) { self.music = music }

  var enabled: Bool { Prefs.shared.browserMusic && !NowPlayingAdapter.available }

  static func appName(_ bundle: String) -> String? {
    NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle).flatMap { Bundle(url: $0)?.infoDictionary?["CFBundleName"] as? String }
      ?? NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.localizedName
  }

  func start() {
    guard enabled, observers.isEmpty else { return }
    let nc = NSWorkspace.shared.notificationCenter
    for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                 NSWorkspace.didActivateApplicationNotification, NSWorkspace.didDeactivateApplicationNotification] {
      observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
        let id = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
        MainActor.assumeIsolated { if let id, Self.browsers.contains(id) { self?.check() } }
      })
    }
    check()   // no prompt here: macOS asks only when the user turns the switch on (Settings › Music)
  }

  func stop() {
    observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }; observers = []
    next?.cancel(); next = nil
    if let t = tab { music.clear(source: t.bundle) }
    tab = nil
  }

  private func running() -> [String] { Self.browsers.filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty } }

  /// Asks (once per browser, by macOS) for permission to read its tabs, when the user turns the setting on. Only
  /// browsers that are running: an Apple Event must never launch one. Off the main thread: the prompt blocks.
  func askPermission() {
    for id in running() {
      Task.detached { _ = BrowserMusic.permissionStatus(id, ask: true); await MainActor.run { [weak self] in self?.check() } }
    }
  }
  func permission(_ id: String, ask: Bool) -> OSStatus { Self.permissionStatus(id, ask: ask) }
  nonisolated static func permissionStatus(_ id: String, ask: Bool) -> OSStatus {
    guard let desc = NSAppleEventDescriptor(bundleIdentifier: id).aeDesc else { return OSStatus(procNotFound) }
    return AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, ask)
  }

  /// One look at the tabs; schedules the next only while a YouTube tab is open (BrowserWatch).
  func check() {
    next?.cancel(); next = nil
    guard enabled else { return }
    let ids = running()
    var found: (BrowserTrack, String, Int, Int)?
    var denied = false
    for id in ids where found == nil {
      let p = permission(id, ask: false)
      guard p == noErr else { denied = denied || p == OSStatus(errAEEventNotPermitted); continue }
      found = tabs(id)
    }
    checks += 1
    log.info("browser check \(self.checks, privacy: .public) running=\(ids.count, privacy: .public) found=\(found != nil, privacy: .public) denied=\(denied, privacy: .public)")
    music.app.browserNote = ids.isEmpty ? nil : denied && found == nil ? "Allow Notchpod in System Settings › Privacy & Security › Automation." : nil
    let appSong = music.app.isPlaying && music.app.player != .other   // Music / Spotify playing wins
    if let (t, id, w, i) = found, !appSong {
      tab = (id, w, i)
      let site = t.site.rawValue, name = "\(site) · \(Self.appName(id) ?? "Browser")"
      // Title-only: the state is unknown, so the song is shown as present (not "playing": no bars that might lie).
      music.apply(NowPlaying(title: t.title, artist: t.artist.isEmpty ? site : t.artist, playing: false, source: name),
                  player: .other, name: name, bundle: id, duration: nil, position: nil)
    } else if found == nil, let t = tab {
      music.clear(source: t.bundle); tab = nil
    }
    if case .checkAgain(let s) = BrowserWatch.next(enabled: enabled, browsersRunning: !ids.isEmpty, youTubeTabOpen: found != nil) {
      next = Task { [weak self] in   // one-shot chain, only while a YouTube tab is open
        try? await Task.sleep(for: .seconds(s))
        guard !Task.isCancelled else { return }
        self?.check()
      }
    }
  }

  /// "window index \t tab index \t URL \t title" for each YouTube tab, first match wins (YouTube Music first).
  private func tabs(_ id: String) -> (BrowserTrack, String, Int, Int)? {
    let title = id == "com.apple.Safari" ? "name" : "title"
    let src = """
    set out to ""
    tell application id "\(id)"
      set wi to 0
      repeat with w in windows
        set wi to wi + 1
        set ti to 0
        repeat with t in tabs of w
          set ti to ti + 1
          set u to URL of t
          if u contains "youtube.com" or u contains "youtu.be" then set out to out & wi & tab & ti & tab & u & tab & (\(title) of t) & linefeed
        end repeat
      end repeat
    end tell
    return out
    """
    var err: NSDictionary?
    guard let s = NSAppleScript(source: src)?.executeAndReturnError(&err).stringValue, err == nil else { return nil }
    let rows = s.split(separator: "\n").map { $0.split(separator: "\t", maxSplits: 3).map(String.init) }.filter { $0.count == 4 }
    let parsed = rows.compactMap { r in BrowserTrack.parse(title: r[3], url: r[2]).map { ($0, id, Int(r[0]) ?? 1, Int(r[1]) ?? 1) } }
    return parsed.first { $0.0.site == .youTubeMusic } ?? parsed.first
  }

  /// Brings the song's tab to the front (one Apple Event, then activates the browser).
  func showTab() {
    guard let t = tab else { return }
    let src = t.bundle == "com.apple.Safari"
      ? "tell application id \"com.apple.Safari\" to set current tab of window \(t.window) to tab \(t.index) of window \(t.window)"
      : "tell application id \"com.google.Chrome\" to set active tab index of window \(t.window) to \(t.index)"
    var err: NSDictionary?
    NSAppleScript(source: src)?.executeAndReturnError(&err)
    NSRunningApplication.runningApplications(withBundleIdentifier: t.bundle).first?.activate()
  }
}
