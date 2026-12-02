import Foundation

// MARK: Per-app exceptions

/// Hide the whole island while chosen apps are in front (Zoom, games, OBS), and ignore Now Playing from
/// chosen players. Both are plain bundle-ID lists; the app re-checks on every app switch (an event, not a poll).
public struct AppExceptions: Equatable, Sendable {
  public var hideWhileFrontmost: [String]
  public var muteNowPlaying: [String]
  public init(hideWhileFrontmost: [String] = [], muteNowPlaying: [String] = []) {
    self.hideWhileFrontmost = hideWhileFrontmost; self.muteNowPlaying = muteNowPlaying
  }
  public func hidesIsland(frontmost: String?) -> Bool { frontmost.map(hideWhileFrontmost.contains) ?? false }
  public func showsNowPlaying(from player: String) -> Bool { !muteNowPlaying.contains(player) }
}

// MARK: Full screen

/// "Something fills this screen": the frontmost app's top normal window covers the whole display, menu-bar strip
/// included. True for a full-screen Space and for a browser's video full screen that stays in the same Space.
/// The island then goes quiet: nothing at rest, hover still opens it, only the pop-ups the Full Screen table allows
/// (`FullScreenPopups`).
public enum FullScreenCover {
  public struct Window: Equatable, Sendable {
    public var pid: Int32, layer: Int, bounds: CGRect
    public init(pid: Int32, layer: Int, bounds: CGRect) { self.pid = pid; self.layer = layer; self.bounds = bounds }
  }
  /// - windows: on-screen windows front to back (CGWindowList order), CG global coordinates; display: its CG bounds.
  /// - topInset: the display's notch/camera band height (NSScreen.safeAreaInsets.top), 0 without a notch.
  public static func covers(display: CGRect, frontPID: Int32?, windows: [Window], topInset: CGFloat = 0) -> Bool {
    // Any normal-layer window of the front app that covers the display counts. Chrome's full screen puts a
    // 115 pt toolbar strip in front of its 1920×1080 content window, so "first window only" missed it.
    guard let frontPID else { return false }
    let mine = windows.filter { $0.pid == frontPID }
    func fills(_ r: CGRect) -> Bool { mine.contains { $0.layer == 0 && $0.bounds.insetBy(dx: -1, dy: -1).contains(r) } }
    if fills(display) { return true }
    // On a notched display, full screen keeps the camera band (topInset) and the app puts a black filler window
    // above the normal layer there; its content starts below the band. A merely zoomed window has no filler.
    guard topInset > 0 else { return false }
    let band = CGRect(x: display.minX, y: display.minY, width: display.width, height: topInset)
    let below = CGRect(x: display.minX, y: display.minY + topInset, width: display.width, height: display.height - topInset)
    return fills(below) && mine.contains { $0.layer > 0 && $0.bounds.insetBy(dx: -1, dy: -1).contains(band) }
  }
}

// MARK: Island Mac mode

/// On the PROLED MacBook Pro Apple's own Dynamic Island owns the notch spot and already shows Now Playing,
/// charging, AirPods and Focus. We then sit to its right and turn our duplicate pop-ups off by default.
public enum IslandMacMode: String, CaseIterable, Sendable {
  case automatic, on, off
  public var title: String { switch self { case .automatic: "Automatic"; case .on: "On"; case .off: "Off" } }

  /// Model identifiers of Macs with Apple's Dynamic Island. Unknown at the time of writing (no hardware, no
  /// public list): Automatic then also accepts a hint the system may give (`osHasIsland`). Fill in when known.
  public static let islandModels: Set<String> = []

  public func isActive(model: String, osMajor: Int, osHasIsland: Bool = false) -> Bool {
    switch self {
    case .on: return true
    case .off: return false
    case .automatic: return osMajor >= 27 && (Self.islandModels.contains(model) || osHasIsland)
    }
  }
}

/// The pop-ups Notchpod can show. Apple's island duplicates some of them.
public enum WingKind: String, CaseIterable, Sendable, Identifiable {
  case volume, battery, accessories, unlock, bluetooth, focus, nowPlaying
  public var id: String { rawValue }
  public var title: String {
    switch self {
    case .volume: "Volume"; case .battery: "Battery & charging"; case .accessories: "Mouse, keyboard & controllers"; case .unlock: "Unlock"; case .bluetooth: "Bluetooth & AirPods"
    case .focus: "Focus"; case .nowPlaying: "Song changes"
    }
  }
  public var symbol: String {
    switch self {
    case .volume: "speaker.wave.2.fill"; case .battery: "battery.100percent.bolt"; case .accessories: "magicmouse.fill"; case .unlock: "lock.open.fill"; case .bluetooth: "airpods"
    case .focus: "moon.fill"; case .nowPlaying: "music.note"
    }
  }
  /// Shown by Apple's island on island Macs; volume, accessory battery and unlock are not.
  public var duplicatedByAppleIsland: Bool { self != .volume && self != .accessories && self != .unlock }
  /// Default on/off. Bluetooth asks for a permission, so it starts off; on island Macs the duplicates start off.
  public func defaultOn(islandMac: Bool) -> Bool {
    if islandMac && duplicatedByAppleIsland { return false }
    return self != .bluetooth
  }
}

// MARK: Shelf + Convert

/// Image formats the shelf/Pocket can convert to (ImageIO encoders present on every supported macOS).
public enum ConvertFormat: String, CaseIterable, Sendable {
  case jpg, png, heic, tiff
  public var title: String { rawValue.uppercased() }
  public var uti: String {
    switch self { case .jpg: "public.jpeg"; case .png: "public.png"; case .heic: "public.heic"; case .tiff: "public.tiff" }
  }
  /// Extensions that already are this format (no conversion offered).
  public var extensions: Set<String> {
    switch self { case .jpg: ["jpg", "jpeg"]; case .png: ["png"]; case .heic: ["heic", "heif"]; case .tiff: ["tif", "tiff"] }
  }
  public static let readable: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "gif", "bmp", "webp", "avif", "psd"]
  public static func canConvert(_ url: URL) -> Bool { readable.contains(url.pathExtension.lowercased()) }
}

/// Where a converted copy goes: next to the original, same base name, new extension; "name 2.ext" if taken.
/// The original is never touched or overwritten.
public func convertedURL(for source: URL, to format: ConvertFormat, exists: (URL) -> Bool) -> URL {
  let dir = source.deletingLastPathComponent(), base = source.deletingPathExtension().lastPathComponent
  var url = dir.appendingPathComponent(base).appendingPathExtension(format.rawValue)
  var n = 2
  while exists(url) || url.standardizedFileURL == source.standardizedFileURL {
    url = dir.appendingPathComponent("\(base) \(n)").appendingPathExtension(format.rawValue); n += 1
  }
  return url
}

/// Folder access: the grant (a folder the user allowed) that covers `folder`, by path components
/// ("/a/Docs2" is not inside "/a/Docs"). Same rule as Daisywheel's folder grants.
public func grantCovering(_ folder: URL, in grants: [URL]) -> URL? {
  let target = folder.standardizedFileURL.pathComponents
  return grants.first { g in
    let p = g.standardizedFileURL.pathComponents
    return p.count <= target.count && Array(target.prefix(p.count)) == p
  }
}

/// The shelf's list of kept files: newest first, no duplicates, capped.
public struct ShelfList: Equatable, Sendable {
  public static let limit = 40
  public private(set) var paths: [String] = []
  public init(paths: [String] = []) { self.paths = Array(paths.prefix(Self.limit)) }
  /// Adds paths (newest first, in drop order). Returns paths pushed out by the cap.
  @discardableResult public mutating func add(_ new: [String]) -> [String] {
    var seen = Set<String>()
    paths = new.filter { seen.insert($0).inserted } + paths.filter { !seen.contains($0) }
    let over = Array(paths.dropFirst(Self.limit)); paths = Array(paths.prefix(Self.limit))
    return over
  }
  public mutating func remove(_ p: String) { paths.removeAll { $0 == p } }
  public mutating func clear() { paths = [] }
}

// MARK: Tour

public enum TourPage: Int, CaseIterable, Sendable {
  case welcome, open, wings, live, music, shelf, clipboard, notes, agents, look, permissions, done
  public var title: String {
    switch self {
    case .welcome: "Welcome to Notchpod."
    case .open: "Hover, click or swipe."
    case .wings: "Little pop-ups, right at the notch."
    case .live: "Live activities beside the notch."
    case .music: "Your music, one glance up."
    case .shelf: "Drop files on the notch. Shake for a Pocket."
    case .clipboard: "Everything you copy, one shortcut away."
    case .notes: "Quick notes and a mirror."
    case .agents: "Your AI agents, at the notch."
    case .look: "Make it yours."
    case .permissions: "Only what you switch on."
    case .done: "You're all set."
    }
  }
  public var text: String {
    switch self {
    case .welcome: "Notchpod turns the notch into a small black island for your music, files, clipboard, notes and day. Here's a one-minute tour."
    case .open: "Rest the pointer on the notch, click it, or swipe down with two fingers to open. Swipe up to close, left or right to skip a song."
    case .wings: "Volume, charging, your AirPods model, a mouse or keyboard's battery and unlocking show up as small pop-ups beside the notch, then tuck away."
    case .live: "Your next event, a timer or stopwatch, a download, the mic or camera in use, a hotspot. Two at once? The second buds off into a bubble."
    case .music: "See what's playing in Music, Spotify or your browser, with artwork and live bars. Turn on song recognition to ask what's playing nearby."
    case .shelf: "Drop files on the notch to keep them for later. While dragging, shake for a Pocket: keep, AirDrop or convert. Downloads show their progress."
    case .clipboard: "Press ⌃⌥V for your clipboard history: search it, filter by type, click to copy again. Passwords are never saved."
    case .notes: "Keep several quick notes and send one to Apple Notes when it's ready. The camera mirror turns on only when you open it."
    case .agents: "Connect Claude Code or Codex with one click in Settings › AI Agents: see each step, approve a command from the island, get a nudge when it's done."
    case .look: "Black or glass, an accent, a theme, the size and your widgets in order. Pick how each display shows it, and what may appear over full-screen apps."
    case .permissions: "Notchpod asks for a permission only when you switch on the feature that needs it. Nothing leaves your Mac, except a sound signature if you use song recognition."
    case .done: "Move the pointer to the notch to open Notchpod. Click the notch with two fingers for Settings. You can replay this tour in Settings › General."
    }
  }
  public var primary: String { switch self { case .welcome: "Take the Tour"; case .done: "Start Using Notchpod"; default: "Continue" } }
  /// Skip jumps to the permissions page (the setup); shown on every page before it.
  public var canSkip: Bool { self.rawValue < TourPage.permissions.rawValue }
}
