import Foundation

// MARK: Paused state (NotchNook: the closed notch goes back to plain after a short grace)

public enum MusicPresence {
  /// How long the closed island keeps the paused song (frozen bars) before it goes back to the plain notch.
  public static let pauseGrace: TimeInterval = 4

  /// Whether the compact island shows music: while playing, and for `pauseGrace` after a pause.
  public static func showsCompact(playing: Bool, pausedAt: Date?, now: Date) -> Bool {
    if playing { return true }
    guard let pausedAt else { return false }
    return now.timeIntervalSince(pausedAt) < pauseGrace
  }

  /// When the answer above changes next without a new event (the one-shot to schedule), or nil.
  public static func nextChange(playing: Bool, pausedAt: Date?, now: Date) -> Date? {
    guard !playing, let pausedAt else { return nil }
    let end = pausedAt.addingTimeInterval(pauseGrace)
    return end > now ? end : nil
  }
}

// MARK: Month scrolling (Alcove: two-finger scroll over the month moves to the previous / next month)

/// One month step per scroll gesture, once the fingers have moved `threshold` pt; momentum is ignored, so a fling
/// never skips several months.
public struct MonthScroller: Equatable, Sendable {
  public static let threshold: CGFloat = 18
  private var sum: CGFloat = 0
  private var fired = false
  public init() {}

  public enum Phase: Sendable { case began, changed, ended, momentum, wheel }

  /// `deltaY` > 0 = content moves down (scrolling up, towards the previous month). Returns -1, +1 or nil.
  public mutating func feed(deltaY: CGFloat, phase: Phase) -> Int? {
    switch phase {
    case .began: sum = 0; fired = false
    case .ended: sum = 0; fired = false; return nil
    case .momentum: return nil
    case .wheel:   // a mouse wheel notch: one step each
      return deltaY == 0 ? nil : (deltaY > 0 ? -1 : 1)
    case .changed: break
    }
    guard !fired else { return nil }
    sum += deltaY
    guard abs(sum) >= Self.threshold else { return nil }
    fired = true
    return sum > 0 ? -1 : 1
  }
}

public extension MonthGrid {
  /// The same day `months` months away, clamped to the target month's length (31 Jan + 1 = 28/29 Feb).
  static func shift(_ date: Date, by months: Int, calendar: Calendar = .current) -> Date {
    calendar.date(byAdding: .month, value: months, to: date) ?? date
  }
}

// MARK: Browser music (App Store build: reading tab titles over Apple Events)

/// A song or video read from a browser tab's title and address. No page script runs: titles only.
public struct BrowserTrack: Equatable, Sendable {
  public var title: String, artist: String, site: Site
  public enum Site: String, Sendable { case youTubeMusic = "YouTube Music", youTube = "YouTube" }

  /// Recognises YouTube Music and YouTube watch tabs. Titles look like
  /// "Open Road Lights • June Arden - YouTube Music", "Song - Artist - YouTube Music", "(3) Video - YouTube".
  /// The idle "YouTube Music" / "YouTube" home tab is not a track (nil).
  public static func parse(title raw: String, url: String) -> BrowserTrack? {
    let u = url.lowercased()
    let site: Site
    if u.contains("music.youtube.com") { site = .youTubeMusic }
    else if u.contains("youtube.com/watch") || u.contains("youtube.com/shorts") || u.contains("youtu.be/") { site = .youTube }
    else { return nil }
    var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    // "(3) " unread-notification prefix and a leading play/pause glyph some extensions add.
    if t.hasPrefix("("), let close = t.firstIndex(of: ")"), t[t.index(after: t.startIndex)..<close].allSatisfy(\.isNumber) {
      t = String(t[t.index(after: close)...]).trimmingCharacters(in: .whitespaces)
    }
    t = t.trimmingCharacters(in: CharacterSet(charactersIn: "▶❚⏸ ").union(.whitespaces))
    for suffix in [" - YouTube Music", " – YouTube Music", " - YouTube", " – YouTube"] where t.hasSuffix(suffix) {
      t = String(t.dropLast(suffix.count)); break
    }
    t = t.trimmingCharacters(in: .whitespaces)
    guard !t.isEmpty, t != "YouTube Music", t != "YouTube" else { return nil }
    if site == .youTubeMusic {
      // The first separator splits song from artist; anything after the artist ("• Album • 2024") is dropped.
      let seps = [" • ", " · ", " - ", " – "].compactMap { t.range(of: $0) }.sorted { $0.lowerBound < $1.lowerBound }
      if let r = seps.first {
        let song = String(t[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
        var artist = String(t[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        if let more = [" • ", " · "].compactMap({ artist.range(of: $0) }).first { artist = String(artist[..<more.lowerBound]) }
        if !song.isEmpty { return BrowserTrack(title: song, artist: artist, site: site) }
      }
    }
    return BrowserTrack(title: t, artist: "", site: site)
  }
}

/// When the browser watcher may check tabs. Never on a timer while no supported browser runs or no YouTube tab is
/// open; while one is, a slow one-shot chain (`interval`), stopped as soon as the tab or the browser is gone.
public enum BrowserWatch {
  public static let interval: TimeInterval = 4
  public enum Next: Equatable, Sendable { case stop, checkAgain(after: TimeInterval) }
  public static func next(enabled: Bool, browsersRunning: Bool, youTubeTabOpen: Bool) -> Next {
    enabled && browsersRunning && youTubeTabOpen ? .checkAgain(after: interval) : .stop
  }
}
