import AppKit
import CoreServices
import NotchpodCore
import Security

/// Now Playing, from three sources, all written to the model through `apply`:
/// - Music and Spotify: their distributed notifications (public, no permission). Controls and Music artwork through
///   Apple Events: Music via the `scripting-targets` entitlement (App Store-safe), Spotify via a temporary exception
///   (website build only). macOS asks "Notchpod wants to control Music" the first time a control is used.
/// - Website build: every app macOS reports as Now Playing (browsers, YouTube Music, podcasts) via the bundled
///   mediaremote-adapter (`NowPlayingAdapter`), with artwork and controls.
/// - App Store build, opt-in: the YouTube / YouTube Music tab title in Safari or Chrome (`BrowserMusic`).
@MainActor final class MusicController {
  let app: AppModel
  var onChange: (NowPlaying?, NowPlaying) -> Void = { _, _ in }
  let adapter = NowPlayingAdapter()
  lazy var browser = BrowserMusic(music: self)
  init(app: AppModel) { self.app = app }

  /// True in the website build (it carries the Spotify Apple Events exception); read from our own signature.
  static let spotifyEntitled: Bool = {
    guard let task = SecTaskCreateFromSelf(nil),
          let v = SecTaskCopyValueForEntitlement(task, "com.apple.security.temporary-exception.apple-events" as CFString, nil) else { return false }
    return (v as? [String])?.contains("com.spotify.client") ?? false
  }()

  func start() {
    adapter.onUpdate = { [weak self] u in self?.adapted(u) }
    adapter.start()
  }
  func stop() { adapter.stop(); browser.stop() }

  /// From DistributedSource. Values arrive as strings. (The website build's adapter already covers Music and Spotify.)
  func note(_ name: String, _ u: [String: String]?) {
    guard !adapter.running else { return }
    let player: AppModel.Player = name == DistributedSource.music ? .music : .spotify
    guard let now = NowPlaying(userInfo: u, source: player.rawValue) else { return }
    let duration = (player == .music ? u?["Total Time"] : u?["Duration"]).flatMap(Double.init).map { $0 / 1000 }
    let position = player == .spotify ? u?["Playback Position"].flatMap(Double.init) : nil
    apply(now, player: player, name: player.rawValue, bundle: player.bundleID, duration: duration, position: position)
  }

  /// The one place the model's song changes. `position` nil: Music sends none (a new track starts at 0; a pause
  /// freezes the running clock). `artwork` nil keeps the current one unless the track changed.
  func apply(_ now: NowPlaying, player: AppModel.Player, name: String, bundle: String?, duration: Double?, position: Double?,
             artwork: NSImage? = nil, keepArtwork: Bool = false) {
    guard Prefs.shared.exceptions.showsNowPlaying(from: player == .other ? (bundle ?? name) : player.rawValue) else { return }
    let old = app.nowPlaying
    let newTrack = old?.title != now.title || old?.artist != now.artist || app.player != player || app.sourceBundleID != bundle
    app.player = player; app.sourceName = name; app.sourceBundleID = bundle
    app.nowPlaying = now
    app.duration = duration
    if let position { app.positionAt = (position, Date()) }
    else if newTrack { app.positionAt = duration == nil ? nil : (0, Date()) }
    else if let p = app.positionAt, old?.playing != now.playing {
      app.positionAt = (old?.playing == true ? p.position + Date().timeIntervalSince(p.date) : p.position, Date())
    }
    if old?.playing == true && !now.playing { app.pausedAt = Date() } else if now.playing { app.pausedAt = nil }
    if let artwork { setArtwork(artwork) }
    else if newTrack && !keepArtwork { setArtwork(nil); fetchArtwork() }
    onChange(old, now)
  }

  /// Nothing plays any more (the adapter reported an empty state, the browser tab closed).
  func clear(source bundle: String?) {
    guard app.sourceBundleID == bundle, let old = app.nowPlaying else { return }
    app.nowPlaying = nil; app.player = nil; app.sourceName = ""; app.sourceBundleID = nil; app.duration = nil; app.positionAt = nil
    app.pausedAt = nil; setArtwork(nil)
    onChange(old, NowPlaying(title: "", artist: "", playing: false, source: ""))
  }

  /// Themes that take the album's colours (Aurora, Dot glyph) hear about each new artwork.
  var onArtwork: (NSImage?) -> Void = { _ in }
  private func setArtwork(_ img: NSImage?) {
    let changed = img !== app.artwork
    app.artwork = img
    app.artworkTint = img.flatMap(ArtworkTint.from)
    if changed { onArtwork(img) }
  }

  private func adapted(_ u: NowPlayingAdapter.Update) {
    log.info("now playing (system): \(u.bundleID ?? "none", privacy: .public) playing=\(u.playing, privacy: .public) artwork=\(u.artwork != nil, privacy: .public) title=\(u.title ?? "", privacy: .private)")
    guard let title = u.title, !title.isEmpty, let bundle = u.bundleID else { clear(source: app.sourceBundleID); return }
    let player: AppModel.Player = bundle == "com.apple.Music" ? .music : bundle == "com.spotify.client" ? .spotify : .other
    let name = player == .other ? (BrowserMusic.appName(bundle) ?? bundle) : player.rawValue
    let now = NowPlaying(title: title, artist: u.artist ?? "", playing: u.playing, source: name)
    apply(now, player: player, name: name, bundle: bundle, duration: u.duration, position: u.elapsed, artwork: u.artwork)
  }

  // MARK: Controls

  enum Command { case playPause, next, previous
    func code(_ p: AppModel.Player) -> (AEEventClass, AEEventID) {
      let cls = p == .music ? fourCC("hook") : fourCC("spfy")
      switch self { case .playPause: return (cls, fourCC("PlPs")); case .next: return (cls, fourCC("Next")); case .previous: return (cls, fourCC("Prev")) }
    }
  }

  func send(_ c: Command) {
    if adapter.running { adapter.send(c); return }   // website build: works for any source
    guard let p = app.player ?? runningPlayer() else { app.musicControl = .unavailable; return }
    guard p != .other else { openPlayer(); return }   // a browser tab: no play/pause without Accessibility
    guard isRunning(p) else { return }   // an Apple Event would launch the player: never do that
    let (cls, id) = c.code(p)
    let target = NSAppleEventDescriptor(bundleIdentifier: p.bundleID!)
    let event = NSAppleEventDescriptor(eventClass: cls, eventID: id, targetDescriptor: target,
                                       returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    do {
      _ = try event.sendEvent(options: [.waitForReply], timeout: 2)
      app.musicControl = .allowed
      if p == .music, app.artwork == nil { fetchArtwork() }
    } catch {
      let code = (error as NSError).code
      log.error("music control \(p.rawValue, privacy: .public) failed code=\(code, privacy: .public)")
      // -1743: the user said no; -10004/-1708/sandbox: not allowed in this build (Spotify in the App Store build).
      app.musicControl = code == -1743 ? .denied : .unavailable
    }
  }

  /// Jumps to `seconds`. The line moves at once (optimistic); the source's next report corrects it.
  /// Music: `set player position` (playback group, rw). Spotify: same verb, website build only. Never launches a player.
  func seek(to seconds: Double) {
    guard app.canSeek, let d = app.duration, d > 0 else { return }
    let t = min(max(0, seconds), d)
    app.positionAt = (t, Date())
    if adapter.running { adapter.seek(t); return }
    guard let p = app.player, p != .other, isRunning(p), let id = p.bundleID else { return }
    var err: NSDictionary?
    _ = NSAppleScript(source: "tell application id \"\(id)\" to set player position to \(t)")?.executeAndReturnError(&err)
    if let err {
      let code = (err[NSAppleScript.errorNumber] as? Int) ?? 0
      log.error("seek \(p.rawValue, privacy: .public) failed code=\(code, privacy: .public)")
      app.musicControl = code == -1743 ? .denied : .unavailable
    } else { app.musicControl = .allowed }
  }

  /// Brings the source to the front: the player app, or the browser tab the song plays in.
  func openPlayer() {
    if app.player == .other, let id = app.sourceBundleID, BrowserMusic.browsers.contains(id) { browser.showTab(); return }
    if let id = app.sourceBundleID, let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { NSWorkspace.shared.open(u) }
  }

  private func runningPlayer() -> AppModel.Player? {
    [.music, .spotify].first { isRunning($0) }
  }
  private func isRunning(_ p: AppModel.Player) -> Bool {
    p.bundleID.map { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty } ?? false
  }

  /// Whether we may already send Apple Events to `p` (never prompts).
  func permitted(_ p: AppModel.Player) -> Bool {
    guard isRunning(p), let id = p.bundleID else { return false }
    let target = NSAppleEventDescriptor(bundleIdentifier: id)
    let (cls, ev) = Command.playPause.code(p)
    guard let desc = target.aeDesc else { return false }
    return AEDeterminePermissionToAutomateTarget(desc, cls, ev, false) == noErr
  }

  /// Music artwork: `raw data of artwork 1 of current track` (library.read group). Only when already permitted,
  /// so a song change never triggers a permission prompt. Spotify artwork needs the network: never.
  func fetchArtwork() {
    guard app.player == .music, !adapter.running, permitted(.music) else { return }
    let script = NSAppleScript(source: "tell application id \"com.apple.Music\" to get raw data of artwork 1 of current track")
    var err: NSDictionary?
    let data = script?.executeAndReturnError(&err).data
    if let data, let img = NSImage(data: data) { setArtwork(img) }
  }

  /// On open: refresh Music's position for the progress line (one Apple Event, only if permitted).
  func refreshPosition() {
    guard app.player == .music, !adapter.running, app.isPlaying, permitted(.music) else { return }
    var err: NSDictionary?
    let r = NSAppleScript(source: "tell application id \"com.apple.Music\" to get player position")?.executeAndReturnError(&err)
    if let v = r?.doubleValue, err == nil { app.positionAt = (v, Date()) }
  }
}

func fourCC(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
