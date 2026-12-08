import AppKit
import NotchpodCore
import Observation

/// Every setting, backed by UserDefaults (launch arguments like `-openOn click` still win).
/// Views bind to these; `onChange` tells the app which part to rebuild. No Save button anywhere.
@MainActor @Observable final class Prefs {
  static let shared = Prefs()
  @ObservationIgnored private let d = UserDefaults.standard
  @ObservationIgnored var onChange: (Change) -> Void = { _ in }
  enum Change { case geometry, look, theme, sources, clipboard, calendar, pocket, exceptions, menuBar, agents, downloads, other }

  // Island
  var openOn: OpenTrigger { didSet { set(openOn.rawValue, "openOn", .geometry) } }
  var motion: MotionStyle { didSet { set(motion.rawValue, "motion", .other) } }
  var look: Look { didSet { set(look.rawValue, "look", .look) } }
  var accent: Accent { didSet { set(accent.rawValue, "accent", .look) } }
  /// Settings › Themes. Opt-in: Classic (nothing extra) until the user picks one.
  var theme: ThemeChoice { didSet { set(theme.raw, "theme", .theme) } }
  /// Settings › Themes › Live motion (festive looks): Live (default), Calm (bursts only) or Off.
  var themeMotion: ThemeMotion { didSet { set(themeMotion.rawValue, "themeMotion", .theme) } }
  var size: IslandSize { didSet { set(size.rawValue, "size", .geometry) } }
  var layout: WidgetLayout { didSet { set(layout.raw, "layout", .geometry) } }
  var idleView: IdleView { didSet { set(idleView.rawValue, "idleView", .other) } }
  var wingStyle: WingStyle { didSet { set(wingStyle.rawValue, "wingStyle", .geometry) } }
  /// Settings › Displays: Show / Only on hover / Off per display UUID. Displays never set follow the 1.x "allDisplays" key.
  var displayModes: [String: DisplayMode] { didSet { d.set(displayModes.mapValues(\.rawValue), forKey: "displayModes"); onChange(.geometry) } }
  var popupTarget: PopupTarget { didSet { set(popupTarget.rawValue, "popupTarget", .other) } }
  func displayMode(_ s: ScreenInfo, among screens: [ScreenInfo]) -> DisplayMode {
    DisplayMode.resolve(s, among: screens, stored: displayModes, legacyAllDisplays: d.object(forKey: "allDisplays") == nil ? nil : d.bool(forKey: "allDisplays"))
  }
  var islandMac: IslandMacMode { didSet { set(islandMac.rawValue, "islandMac", .geometry) } }
  var haptics: Bool { didSet { set(haptics, "haptics", .other) } }
  var menuBarIcon: Bool { didSet { set(menuBarIcon, "menuBarIcon", .menuBar) } }
  var gestures: Bool { didSet { set(gestures, "gestures", .other) } }
  /// When something fills the screen the island goes quiet (nothing at rest, hover opens, pop-ups per Settings › Full Screen).
  /// Geometry: the panel joins full-screen Spaces only with this on.
  var quietFullScreen: Bool { didSet { set(quietFullScreen, "quietFullScreen", .geometry) } }
  /// Settings › Full Screen: which pop-ups still show while quiet, and whether hovering the notch opens the island.
  var fullScreenPopups: [PopupKind: Bool] { didSet { for (k, v) in fullScreenPopups { d.set(v, forKey: "fullScreen.\(k.rawValue)") }; onChange(.other) } }
  var fullScreenHover: Bool { didSet { set(fullScreenHover, "fullScreenHover", .other) } }
  func showsInFullScreen(_ k: PopupKind) -> Bool { FullScreenPopups.shows(k, fullScreenPopups) }

  /// Microphone or camera in use by another app: a small indicator beside the notch (no prompt, nothing recorded).
  var captureOn: Bool { didSet { set(captureOn, "captureOn", .sources) } }
  /// Internet through an iPhone hotspot (a metered connection): a small indicator beside the notch.
  var hotspotOn: Bool { didSet { set(hotspotOn, "hotspotOn", .sources) } }

  // Pop-ups
  var wings: [WingKind: Bool] { didSet { for (k, v) in wings { d.set(v, forKey: "wing.\(k.rawValue)") }; onChange(.sources) } }
  /// Becomes true the first time macOS reports a Focus change to us. Until then the Focus option is not offered.
  var focusSeen: Bool { didSet { set(focusSeen, "focusSeen", .other) } }

  /// App Store build: read YouTube / YouTube Music tab titles in Safari and Chrome (opt-in; macOS asks per browser).
  var browserMusic: Bool { didSet { set(browserMusic, "browserMusic", .sources) } }
  /// "What's playing?" on the music card (ShazamKit; the microphone is asked for on first use). Off by default.
  var songRecognition: Bool { didSet { set(songRecognition, "songRecognition", .other) } }

  // Timer (Settings › Calendar & Timer): start buttons in minutes, and the sound when it ends.
  var timerPresets: [Int] { didSet { set(timerPresets, "timerPresets", .other) } }
  var timerSound: Bool { didSet { set(timerSound, "timerSound", .other) } }
  var timerSoundName: String { didSet { set(timerSoundName, "timerSoundName", .other) } }
  /// Settings › Gestures: which sideways swipe plays the next song.
  var swipeSongs: SwipeSongs { didSet { set(swipeSongs.rawValue, "swipeSongs", .other) } }

  // Shelf + Pocket
  var shakeToPocket: Bool { didSet { set(shakeToPocket, "shakeToPocket", .pocket) } }
  var shakeSensitivity: ShakeDetector.Sensitivity { didSet { set(shakeSensitivity.rawValue, "shakeSensitivity", .pocket) } }

  // Clipboard
  var clipboardOn: Bool { didSet { set(clipboardOn, "clipboardOn", .clipboard) } }
  var clipboardInNotch: Bool { didSet { set(clipboardInNotch, "clipboardInNotch", .other) } }
  var clipboardLimit: Int { didSet { set(clipboardLimit, "clipboardLimit", .clipboard) } }
  var clipboardRetention: ClipRetention { didSet { set(clipboardRetention.rawValue, "clipboardRetention", .clipboard) } }
  var clipboardClearOnQuit: Bool { didSet { set(clipboardClearOnQuit, "clipboardClearOnQuit", .other) } }
  var clipboardIgnored: [String] { didSet { set(clipboardIgnored, "clipboardIgnored", .other) } }
  var clipboardHotkey: Bool { didSet { set(clipboardHotkey, "clipboardHotkey", .clipboard) } }

  // Calendar, lock screen, exceptions
  var calendarOn: Bool { didSet { set(calendarOn, "calendarOn", .calendar) } }
  var weekNumbers: Bool { didSet { set(weekNumbers, "weekNumbers", .other) } }
  var lockSounds: Bool { didSet { set(lockSounds, "lockSounds", .other) } }
  var lockRow: Bool { didSet { set(lockRow, "lockRow", .other) } }
  var hideWhileFrontmost: [String] { didSet { set(hideWhileFrontmost, "hideWhileFrontmost", .exceptions) } }
  var muteNowPlaying: [String] { didSet { set(muteNowPlaying, "muteNowPlaying", .exceptions) } }

  var onboarded: Bool { didSet { set(onboarded, "onboarded", .other) } }

  // AI agents: everything off until the user connects an agent.
  var agentOn: [AgentKind: Bool] { didSet { for (k, v) in agentOn { d.set(v, forKey: "agent.\(k.rawValue).on") }; onChange(.agents) } }
  /// The first event from that agent arrived (the Connect sheet's check).
  var agentVerified: [AgentKind: Bool] { didSet { for (k, v) in agentVerified { d.set(v, forKey: "agent.\(k.rawValue).verified") }; onChange(.other) } }
  var agentDisplay: [AgentEventKind: AgentDisplay] { didSet { for (k, v) in agentDisplay { d.set(v.rawValue, forKey: "agentDisplay.\(k.rawValue)") }; onChange(.agents) } }
  var agentSounds: Bool { didSet { set(agentSounds, "agentSounds", .other) } }
  var agentDetails: Bool { didSet { set(agentDetails, "agentDetails", .agents) } }
  var agentApprove: Bool { didSet { set(agentApprove, "agentApprove", .other) } }
  /// A live status beside the notch for states set to "Beside the notch" (Settings › Agents). Off: only pop-ups.
  var agentLiveStatus: Bool { didSet { set(agentLiveStatus, "agentLiveStatus", .agents) } }
  var agentMuted: [String] { didSet { set(agentMuted, "agentMuted", .agents) } }
  func display(_ k: AgentEventKind) -> AgentDisplay { agentDisplay[k] ?? k.defaultDisplay }
  var anyAgentOn: Bool { agentOn.values.contains(true) }

  // Downloads, notes, mirror
  var downloadsOn: Bool { didSet { set(downloadsOn, "downloadsOn", .downloads) } }
  var downloadsDoneWing: Bool { didSet { set(downloadsDoneWing, "downloadsDoneWing", .other) } }
  /// Offer Apple Notes (share sheet) when the island closes after typing in a note. Off by default.
  var notesAskAppleNotes: Bool { didSet { set(notesAskAppleNotes, "notesAskAppleNotes", .other) } }
  var mirrorOn: Bool { didSet { set(mirrorOn, "mirrorOn", .other) } }
  var mirrorStart: MirrorStart { didSet { set(mirrorStart.rawValue, "mirrorStart", .other) } }
  /// The card's last Show / Hide (what "Last used" follows).
  var mirrorLastShown: Bool { didSet { set(mirrorLastShown, "mirrorLastShown", .other) } }
  var mirrorTipSeen: Bool { didSet { set(mirrorTipSeen, "mirrorTipSeen", .other) } }

  var exceptions: AppExceptions { AppExceptions(hideWhileFrontmost: hideWhileFrontmost, muteNowPlaying: muteNowPlaying) }
  func wingOn(_ k: WingKind) -> Bool { wings[k] ?? true }

  private init() {
    let d = UserDefaults.standard
    func s(_ k: String) -> String? { d.string(forKey: k) }
    func b(_ k: String, _ def: Bool) -> Bool { d.object(forKey: k) == nil ? def : d.bool(forKey: k) }
    openOn = OpenTrigger(rawValue: s("openOn") ?? "") ?? .hover
    motion = MotionStyle(rawValue: s("motion") ?? "") ?? .spring
    look = Look(rawValue: s("look") ?? "") ?? .black
    accent = Accent(rawValue: s("accent") ?? "") ?? .champagne
    theme = ThemeChoice(raw: s("theme"))
    themeMotion = ThemeMotion(rawValue: s("themeMotion") ?? "") ?? .live
    size = IslandSize(rawValue: s("size") ?? "") ?? .standard
    layout = WidgetLayout(raw: s("layout"))
    idleView = IdleView(rawValue: s("idleView") ?? "") ?? .auto
    wingStyle = WingStyle(rawValue: s("wingStyle") ?? "") ?? .beside
    displayModes = (d.dictionary(forKey: "displayModes") as? [String: String] ?? [:]).compactMapValues(DisplayMode.init(rawValue:))
    popupTarget = PopupTarget(rawValue: s("popupTarget") ?? "") ?? .activeDisplay
    let mac = IslandMacMode(rawValue: s("islandMac") ?? "") ?? .automatic
    islandMac = mac
    haptics = b("haptics", true)
    menuBarIcon = b("menuBarIcon", true)
    gestures = b("gestures", true)
    quietFullScreen = b("quietFullScreen", true)
    // 1.1's "Approvals still show in full screen" moves into the table once, then its key goes.
    let legacy = d.object(forKey: "agentFullScreenApprovals") == nil ? nil : d.bool(forKey: "agentFullScreenApprovals")
    let table = FullScreenPopups.load(stored: { d.object(forKey: "fullScreen.\($0.rawValue)") == nil ? nil : d.bool(forKey: "fullScreen.\($0.rawValue)") },
                                      legacyApprovals: legacy)
    if legacy != nil { d.set(table[.agentApproval], forKey: "fullScreen.agentApproval"); d.removeObject(forKey: "agentFullScreenApprovals") }
    fullScreenPopups = table
    fullScreenHover = b("fullScreenHover", true)
    let island = mac.isActive(model: Self.model, osMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
    // The older `-bluetooth YES` launch flag still turns the Bluetooth wings on.
    wings = Dictionary(uniqueKeysWithValues: WingKind.allCases.map { k in
      (k, b("wing.\(k.rawValue)", k == .bluetooth ? d.bool(forKey: "bluetooth") : k.defaultOn(islandMac: island)))
    })
    captureOn = b("captureOn", true)
    hotspotOn = b("hotspotOn", true)
    focusSeen = d.bool(forKey: "focusSeen")
    browserMusic = d.bool(forKey: "browserMusic")
    songRecognition = d.bool(forKey: "songRecognition")
    timerPresets = d.array(forKey: "timerPresets") as? [Int] ?? TimerPresets.defaults
    timerSound = b("timerSound", true)   // 1.0 always played Glass: on by default keeps that
    timerSoundName = s("timerSoundName") ?? "Glass"
    swipeSongs = SwipeSongs(rawValue: s("swipeSongs") ?? "") ?? .natural
    shakeToPocket = b("shakeToPocket", true)
    shakeSensitivity = ShakeDetector.Sensitivity(rawValue: s("shakeSensitivity") ?? "") ?? .normal
    clipboardOn = d.bool(forKey: "clipboardOn")
    clipboardInNotch = d.bool(forKey: "clipboardInNotch")
    clipboardLimit = d.object(forKey: "clipboardLimit") == nil ? 200 : d.integer(forKey: "clipboardLimit")
    clipboardRetention = ClipRetention(rawValue: s("clipboardRetention") ?? "") ?? .month
    clipboardClearOnQuit = d.bool(forKey: "clipboardClearOnQuit")
    clipboardIgnored = d.stringArray(forKey: "clipboardIgnored") ?? ClipPolicy.defaultIgnoredApps
    clipboardHotkey = b("clipboardHotkey", true)
    calendarOn = d.bool(forKey: "calendarOn")
    weekNumbers = d.bool(forKey: "weekNumbers")
    lockSounds = d.bool(forKey: "lockSounds")
    lockRow = d.bool(forKey: "lockRow")
    hideWhileFrontmost = d.stringArray(forKey: "hideWhileFrontmost") ?? []
    muteNowPlaying = d.stringArray(forKey: "muteNowPlaying") ?? []
    onboarded = d.bool(forKey: "onboarded")
    agentOn = Dictionary(uniqueKeysWithValues: AgentKind.allCases.map { ($0, d.bool(forKey: "agent.\($0.rawValue).on")) })
    agentVerified = Dictionary(uniqueKeysWithValues: AgentKind.allCases.map { ($0, d.bool(forKey: "agent.\($0.rawValue).verified")) })
    agentDisplay = Dictionary(uniqueKeysWithValues: AgentEventKind.configurable.map { k in
      (k, AgentDisplay(rawValue: s("agentDisplay.\(k.rawValue)") ?? "") ?? k.defaultDisplay)
    })
    agentSounds = d.bool(forKey: "agentSounds")
    agentDetails = d.bool(forKey: "agentDetails")
    agentApprove = b("agentApprove", true)
    agentLiveStatus = b("agentLiveStatus", true)
    agentMuted = d.stringArray(forKey: "agentMuted") ?? []
    downloadsOn = d.bool(forKey: "downloadsOn")
    downloadsDoneWing = b("downloadsDoneWing", true)
    notesAskAppleNotes = d.bool(forKey: "notesAskAppleNotes")
    mirrorOn = d.bool(forKey: "mirrorOn")
    mirrorStart = MirrorStart(rawValue: s("mirrorStart") ?? "") ?? .last
    mirrorLastShown = b("mirrorLastShown", true)
    mirrorTipSeen = d.bool(forKey: "mirrorTipSeen")
  }

  private func set(_ v: Any, _ key: String, _ change: Change) { d.set(v, forKey: key); onChange(change) }

  /// Puts every setting back to its default (Settings › General › Reset). Shelf, history and grants are kept.
  func resetAll() {
    for k in d.dictionaryRepresentation().keys where !k.hasSuffix(".folder") && !["onboarded", "focusSeen", "shelfBookmarks", "folderGrants", "downloadsBookmark"].contains(k) { d.removeObject(forKey: k) }
    let fresh = Prefs()
    openOn = fresh.openOn; motion = fresh.motion; look = fresh.look; accent = fresh.accent; theme = fresh.theme; themeMotion = fresh.themeMotion; size = fresh.size; layout = fresh.layout
    idleView = fresh.idleView; wingStyle = fresh.wingStyle; displayModes = fresh.displayModes; popupTarget = fresh.popupTarget; islandMac = fresh.islandMac
    haptics = fresh.haptics; browserMusic = fresh.browserMusic; songRecognition = fresh.songRecognition; menuBarIcon = fresh.menuBarIcon; gestures = fresh.gestures; quietFullScreen = fresh.quietFullScreen
    fullScreenPopups = fresh.fullScreenPopups; fullScreenHover = fresh.fullScreenHover; wings = fresh.wings; captureOn = fresh.captureOn; hotspotOn = fresh.hotspotOn; shakeToPocket = fresh.shakeToPocket
    timerPresets = fresh.timerPresets; timerSound = fresh.timerSound; timerSoundName = fresh.timerSoundName; swipeSongs = fresh.swipeSongs
    shakeSensitivity = fresh.shakeSensitivity; clipboardOn = fresh.clipboardOn; clipboardInNotch = fresh.clipboardInNotch
    clipboardLimit = fresh.clipboardLimit; clipboardRetention = fresh.clipboardRetention; clipboardClearOnQuit = fresh.clipboardClearOnQuit
    clipboardIgnored = fresh.clipboardIgnored; clipboardHotkey = fresh.clipboardHotkey; calendarOn = fresh.calendarOn
    weekNumbers = fresh.weekNumbers; lockSounds = fresh.lockSounds; lockRow = fresh.lockRow
    hideWhileFrontmost = fresh.hideWhileFrontmost; muteNowPlaying = fresh.muteNowPlaying
    agentOn = fresh.agentOn; agentVerified = fresh.agentVerified; agentDisplay = fresh.agentDisplay; agentSounds = fresh.agentSounds
    agentDetails = fresh.agentDetails; agentApprove = fresh.agentApprove
    agentLiveStatus = fresh.agentLiveStatus; agentMuted = fresh.agentMuted; downloadsOn = fresh.downloadsOn; downloadsDoneWing = fresh.downloadsDoneWing; notesAskAppleNotes = fresh.notesAskAppleNotes; mirrorOn = fresh.mirrorOn
    mirrorStart = fresh.mirrorStart; mirrorLastShown = fresh.mirrorLastShown; mirrorTipSeen = fresh.mirrorTipSeen
  }

  /// "Mac17,7" (sysctl hw.model).
  static let model: String = {
    var size = 0
    sysctlbyname("hw.model", nil, &size, nil, 0)
    var buf = [CChar](repeating: 0, count: max(size, 1))
    sysctlbyname("hw.model", &buf, &size, nil, 0)
    return String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
  }()

  var islandMacActive: Bool { islandMac.isActive(model: Self.model, osMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion) }
}
