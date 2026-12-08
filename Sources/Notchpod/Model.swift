import AppKit
import NotchpodCore
import Observation

/// Live facts the island, Settings and the tour show. One instance; every source writes here on the main actor.
@MainActor @Observable final class AppModel {
  // System
  var power: PowerSnapshot?
  var volume: VolumeReading?
  var focusOn: Bool?
  var lastGesture: Swipe?
  var lastGestureAt = Date.distantPast

  // Music
  var nowPlaying: NowPlaying?
  var player: Player?            // which app the song comes from
  var sourceName = ""            // shown under the song: "Music", "Spotify", "YouTube Music · Chrome"
  var sourceBundleID: String?    // its app (badge icon, "show the player")
  var artwork: NSImage?
  var artworkHover: CGPoint?     // pointer over the open artwork (0…1), drives its 3D tilt; nil = not hovered
  var artworkTint: NSColor?      // a light, saturated colour from the artwork (artist text, bars, progress, glow)
  var themeAccent: NSColor?      // a festive theme's colour for the same accents (Settings › Themes)
  var themeArtwork: NSImage?     // a festive theme's picture for songs without artwork
  var pausedAt: Date?            // when the song was paused: the closed island keeps it for a short grace
  var browserNote: String?       // App Store build: why browser music is not showing (permission, no tab)
  var duration: Double?          // s, when the player tells us
  var positionAt: (position: Double, date: Date)?
  var seekHover = false          // pointer over the open progress line: it grows a little
  var scrub: Double?             // 0…1 while the progress line is dragged (thumb + time bubble); nil = not dragging
  var musicControl: MusicControl = .unknown
  var recognition = SongRecognition.idle   // "What's playing?" (opt-in)

  // Timer
  var timer = CountdownTimer()
  var tick = Date()              // bumped once a second only while a timer runs (drives the compact countdown)

  // Calendar
  var events: [AgendaEvent] = []
  var agendaTick = Date()        // bumped when an event starts/ends (one-shot), so "10:30" turns into "Now"
  var calendarAccess: Access = .notAsked
  var selectedDay = Date()
  var monthStep = 0              // last month scroll direction (+1 next, -1 previous): the month slides that way

  // Shelf
  var shelf: [ShelfFile] = []
  var dropTarget: DropTarget?    // a file drag is over the open island
  var dragActive = false

  // Clipboard
  var clips = ClipHistory()
  var clipboardAccess: Access = .notAsked
  var clipQuery = ""
  var clipKind: ClipItem.Kind?
  var clipPinnedOnly = false

  var capture = CaptureState.idle   // another app using the microphone or a camera
  var hotspot = false               // the Mac's internet comes through a metered link (an iPhone hotspot)
  var stopwatch = Stopwatch()
  var calc = Calculator()   // the calculator card keeps its line while the island is closed
  var timerMode = TimerMode.timer   // the Timer card shows the countdown or the stopwatch
  enum TimerMode { case timer, stopwatch }

  // Permissions shown in Settings › Privacy
  var bluetoothAccess: Access = .notAsked

  // AI agents
  var agents = AgentBoard()
  var agentLive: AgentSession?   // what the closed notch shows (set by AgentCenter from the board + Settings)
  var agentLiveCount = 0
  var agentSeen: [AgentKind: Date] = [:]   // last event per agent this run (the Connect sheet's check)

  // Downloads, notes, mirror
  var downloads: [DownloadItem] = []
  var downloadsFolder: String?   // the granted folder's name, nil = not granted
  var notes = NotesStore()
  var notesList = false          // the Notes card shows the list instead of the current note
  var noteTurn = 0               // bumped on ‹ › + and opening from the list: the editor slides
  var noteStep = 1               // which way it slides (+1 from the right, -1 from the left)
  var cameraAccess: Access = .notAsked
  var mirrorShown = true   // this opening of the island: the card shows the camera (MirrorStart decides on open)

  enum Access: Equatable { case notAsked, allowed, denied, ask }
  enum DropTarget: Equatable { case shelf, airdrop }
  enum MusicControl: Equatable { case unknown, allowed, denied, unavailable }

  enum Player: String {
    case music = "Music", spotify = "Spotify"
    /// A browser tab (App Store build) or any app macOS reports as Now Playing (website build).
    case other = "Other"
    var bundleID: String? { switch self { case .music: "com.apple.Music"; case .spotify: "com.spotify.client"; case .other: nil } }
  }
  /// Controls (play/pause/skip) work for this source in this build.
  var hasControls: Bool { player == .music || player == .spotify || (player == .other && NowPlayingAdapter.available) }

  /// The progress line can seek: website build (adapter: any source), Music (playback group: `player position` rw),
  /// Spotify where its Apple Events exception exists (website build). App Store browser tabs: titles only, no seek.
  var canSeek: Bool {
    NowPlayingAdapter.available || player == .music || (player == .spotify && MusicController.spotifyEntitled)
  }
  var seekNote: String {
    player == .spotify ? "Jumping in a Spotify song needs the website version of Notchpod."
      : "Jumping in a browser tab isn't possible in the App Store version: it can only read the tab's title."
  }

  var isPlaying: Bool { nowPlaying?.playing == true }
  /// "Now" for agenda decisions (the demo model pins it to a sample morning).
  @ObservationIgnored var clock: () -> Date = Date.init
  var headline: AgendaEvent? { Agenda.headline(events, now: clock()) }

  /// Every live activity running now, most important first: an agent that needs you, a timer, an agent at work, a
  /// download, then the idle-view choice (music / next event). `urgent` must take the pill (`LivePair.arrange`).
  func live(idle: IdleView) -> (active: [Compact], urgent: Compact?) {
    var a: [Compact] = []
    if agentLive?.attention == true { a.append(.agent) }
    if timer.isActive || timer.state == .finished { a.append(.timer) }
    if agentLive != nil && !a.contains(.agent) { a.append(.agent) }
    if stopwatch.isActive { a.append(.stopwatch) }
    if capture.active { a.append(.capture) }
    if !downloads.isEmpty { a.append(.download) }
    switch idle {
    case .nothing: break
    case .music: if showsMusic { a.append(.music) }
    case .calendar: if headline != nil { a.append(.calendar) }
    case .auto: if showsMusic { a.append(.music) } else if headline != nil { a.append(.calendar) }
    }
    if hotspot { a.insert(.hotspot, at: a.firstIndex(of: .calendar) ?? a.endIndex) }
    let urgent: Compact? = agentLive?.attention == true ? .agent : timer.state == .finished ? .timer : nil
    return (a, urgent)
  }
  typealias Compact = LiveKind
  /// Playing, or paused less than `MusicPresence.pauseGrace` ago (bars frozen), then the plain notch again.
  var showsMusic: Bool { nowPlaying != nil && MusicPresence.showsCompact(playing: isPlaying, pausedAt: pausedAt, now: Date()) }
}

/// A file kept on the shelf (resolved from its security-scoped bookmark).
struct ShelfFile: Identifiable, Equatable {
  var url: URL
  var id: String { url.path }
  var name: String { url.lastPathComponent }
  static func == (a: ShelfFile, b: ShelfFile) -> Bool { a.url == b.url }
}
