import AppKit
import NotchpodCore
import os
import ServiceManagement
import SwiftUI

let log = Logger(subsystem: "app.notchpod", category: "app")

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
  var model = AppModel()
  let prefs = Prefs.shared
  let actions = Actions()
  private(set) var islands: [IslandController] = []
  private let power = PowerSource(), volume = VolumeSource(), bluetooth = BluetoothSource(), distributed = DistributedSource()
  private let accessories = AccessorySource()
  private let capture = CaptureSource()
  private let hotspot = HotspotSource()
  private let recognizer = SongRecognizer()
  private var recognitionClear: Task<Void, Never>?
  private(set) lazy var music = MusicController(app: model)
  private(set) lazy var calendar = CalendarSource(app: model)
  private(set) lazy var shelf = ShelfStore(app: model)
  private(set) lazy var clipboard = ClipboardController(app: model)
  private(set) lazy var clipShelf = ClipboardShelf(app: model, clipboard: clipboard)
  private(set) lazy var agents = AgentCenter(app: model)
  private(set) lazy var downloads = DownloadsWatcher(app: model)
  private(set) lazy var notes = NotesController(app: model)
  private let grants = FolderGrants()
  private let pointer = PointerWatcher()
  private let hotkey = HotKey()
  private lazy var pocket = PocketController(actions: .init(
    keep: { [weak self] in self?.keep($0) }, airdrop: { [weak self] in self?.airdrop($0) }, convert: { [weak self] in self?.convert($0, $1) }))
  private var heal: Task<Void, Never>?
  private var rebuildSoon: Task<Void, Never>?
  private var timerEnd: Task<Void, Never>?
  private var pauseGrace: Task<Void, Never>?
  private var timerTick: Task<Void, Never>?
  private var livePair = LivePair.none   // what the pill and the bubble show at rest (kept so the pill doesn't jump)
  private var observers: [(NotificationCenter, NSObjectProtocol)] = []
  private var settingsWindow: NSWindow?
  private var tourWindow: NSWindow?
  let tour = TourModel()
  private var lockPanel: NSPanel?
  private let timerActivity = LiveActivities.make()

  func applicationDidFinishLaunching(_ n: Notification) {
    let env = ProcessInfo.processInfo.environment
    log.info("launch sandboxed=\(env["APP_SANDBOX_CONTAINER_ID"] != nil, privacy: .public) macOS=\(ProcessInfo.processInfo.operatingSystemVersionString, privacy: .public) model=\(Prefs.model, privacy: .public) islandMac=\(self.prefs.islandMacActive, privacy: .public)")
    NSApp.mainMenu = Self.mainMenu()
    updateStatusItem()
    wireActions()
    prefs.onChange = { [weak self] c in self?.prefsChanged(c) }
    grants.load()
    shelf.load()
    notes.load()
    model.cameraAccess = MirrorCamera.access   // reads the status only; asking happens when Mirror is turned on
    rebuild(reason: "launch")
    wireSources()
    observeSystem()
    themeOpenState()
    applyFeatures()
    var testRun = false
    #if DEBUG
    let auto = UserDefaults.standard.integer(forKey: "autoOpenClose")
    autoOpenClose(auto)
    if UserDefaults.standard.bool(forKey: "memoryProbe") { memoryProbe() }
    if UserDefaults.standard.bool(forKey: "sweepDemo") { sweepDemo() }
    if UserDefaults.standard.bool(forKey: "popupDemo") { popupDemo() }
    if UserDefaults.standard.bool(forKey: "sleighDemo") { sleighDemo() }
    if Probe.island { runIslandProbe() }
    if Probe.settings { runSettingsProbe() }
    testRun = auto > 0 || Probe.island || Probe.settings
    #endif
    // First run: the tour comes to the front and takes the keyboard (arrow keys, Return, Esc work at once).
    // `-noTour YES` skips it (energy measurements).
    if !prefs.onboarded && !testRun && !UserDefaults.standard.bool(forKey: "noTour") { showTour() }
  }

  /// Reopening the app (Finder, Spotlight, Launchpad) opens Settings: the island has no Dock icon.
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showSettings(); return false }

  func applicationWillTerminate(_ n: Notification) {
    music.stop(); power.stop(); volume.stop(); bluetooth.stop(); accessories.stop(); capture.stop(); hotspot.stop(); distributed.stop(); calendar.stop(); clipboard.stop(); hotkey.unregister()
    agents.stop(); downloads.stop(); notes.flush(); MirrorCamera.shared.run(false)
    if prefs.clipboardClearOnQuit { clipboard.wipe() } else { clipboard.save() }
    observers.forEach { $0.0.removeObserver($0.1) }
  }

  #if DEBUG
  /// Test hook (`-autoOpenClose N`): hovers in and out N times by itself (peek -> open -> close), then shows one wing,
  /// so the morph can be measured without touching the mouse. `-measureExtras YES` also times a wing → open morph,
  /// the compact live activity, the menu-bar-safe wing and the clipboard shelf.
  private func autoOpenClose(_ n: Int) {
    guard n > 0 else { return }
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(2))
      for _ in 0..<n {
        self?.primary?.send(.enter); try? await Task.sleep(for: .seconds(1.5))
        self?.primary?.send(.exit); try? await Task.sleep(for: .seconds(1.5))
      }
      self?.show(Wing(symbol: "sparkles", label: "Test", value: "Wing", seconds: 1.2))   // the wing in/out path too
      try? await Task.sleep(for: .seconds(2))
      if UserDefaults.standard.bool(forKey: "measureExtras"), let self {
        self.show(Wing(symbol: "speaker.wave.2.fill", label: "Volume", value: "50 %", seconds: 3, level: 0.5))
        try? await Task.sleep(for: .seconds(0.8))
        self.primary?.send(.click); try? await Task.sleep(for: .seconds(1.2))   // wing → open
        self.primary?.forceClose(); try? await Task.sleep(for: .seconds(1.5))
        self.primary?.setCompact(.timer); try? await Task.sleep(for: .seconds(1.2))   // closed → compact
        // Hover over the live activity: compact → swell → open → close back to compact (the Atoll two-stage motion).
        self.primary?.send(.enter); try? await Task.sleep(for: .seconds(1.5))
        self.primary?.send(.exit); try? await Task.sleep(for: .seconds(1.5))
        self.primary?.setCompact(.music); try? await Task.sleep(for: .seconds(1.2))   // a swap: out, squash, grow, in
        // Two activities: the timer buds off into the bubble, the island opens and closes over it, then it merges back.
        self.primary?.setLive(LivePair(main: .music, bubble: .timer)); try? await Task.sleep(for: .seconds(1.4))
        self.primary?.send(.enter); try? await Task.sleep(for: .seconds(1.5))
        self.primary?.send(.exit); try? await Task.sleep(for: .seconds(1.5))
        self.primary?.setLive(LivePair(main: .music)); try? await Task.sleep(for: .seconds(1.2))
        self.primary?.setCompact(nil); try? await Task.sleep(for: .seconds(1.2))
        // A pop-up replaced by a wider one (the wing resizes to its text), then a song change cross-fade while open.
        self.show(Wing(symbol: "speaker.wave.2.fill", label: "Volume", value: "50 %", seconds: 1.4, level: 0.5))
        try? await Task.sleep(for: .seconds(0.6))
        self.show(Wing(symbol: "keyboard", label: "MX Keys", value: "Disconnected", seconds: 1.2))
        try? await Task.sleep(for: .seconds(1.8))
        self.show(AccessoryBattery.wing(name: "Magic Mouse", kind: .magicMouse, percent: 82, connected: true))   // the ring draws
        try? await Task.sleep(for: .seconds(3.2))
        self.primary?.send(.click); try? await Task.sleep(for: .seconds(0.8))
        self.primary?.measure("song change", seconds: 0.6)
        self.music.apply(NowPlaying(title: "Test \(Int.random(in: 1...99))", artist: "Notchpod", playing: true, source: "Music"),
                         player: .music, name: "Music", bundle: "com.apple.Music", duration: 200, position: 10, artwork: DemoData.artwork())
        try? await Task.sleep(for: .seconds(0.8))
        // The open artwork's 3D tilt toward the pointer and its spring back.
        self.primary?.measure("artwork tilt", seconds: 0.6)
        self.model.artworkHover = CGPoint(x: 0.85, y: 0.2)
        try? await Task.sleep(for: .seconds(0.8))
        self.primary?.measure("artwork tilt back", seconds: 0.6)
        self.model.artworkHover = nil
        try? await Task.sleep(for: .seconds(0.8))
        // The progress line: hover grows it + thumb, a drag with the time bubble, release jumps (model only:
        // the test never seeks a real player).
        self.primary?.measure("seek hover", seconds: 0.6)
        self.model.seekHover = true
        try? await Task.sleep(for: .seconds(0.8))
        self.primary?.measure("seek drag", seconds: 0.6)
        for i in 0..<30 { self.model.scrub = 0.2 + Double(i) * 0.015; try? await Task.sleep(for: .milliseconds(16)) }
        try? await Task.sleep(for: .seconds(0.3))
        self.primary?.measure("seek release", seconds: 0.6)
        self.model.positionAt = (0.65 * 200, Date()); self.model.scrub = nil; self.model.seekHover = false
        try? await Task.sleep(for: .seconds(0.8))
        self.primary?.measure("month change", seconds: 0.6)
        self.model.monthStep = 1
        withAnimation(.spring(duration: 0.32, bounce: 0.12)) { self.model.selectedDay = MonthGrid.shift(self.model.selectedDay, by: 1) }
        try? await Task.sleep(for: .seconds(0.8))
        if self.prefs.layout.contains(.notes) {   // `-layout notes,music`: page turn and list ↔ note (view state only, no note changes)
          self.primary?.measure("note turn", seconds: 0.6)
          self.model.noteStep = 1
          withAnimation(.spring(duration: 0.28, bounce: 0.08)) { self.model.noteTurn += 1 }
          try? await Task.sleep(for: .seconds(0.8))
          self.primary?.measure("notes list", seconds: 0.6)
          self.model.notesList = true; try? await Task.sleep(for: .seconds(0.8))
          self.primary?.measure("notes back", seconds: 0.6)
          self.model.notesList = false; try? await Task.sleep(for: .seconds(0.8))
        }
        self.primary?.forceClose(); try? await Task.sleep(for: .seconds(1.0))
        // Quiet (something fills the screen): hover still opens and closes the island.
        log.info("autoOpenClose quiet on")
        self.primary?.setQuiet(true); self.primary?.send(.enter); try? await Task.sleep(for: .seconds(1.5))
        self.primary?.send(.exit); try? await Task.sleep(for: .seconds(1.5))
        self.primary?.setQuiet(false); log.info("autoOpenClose quiet off"); try? await Task.sleep(for: .seconds(1.2))
        // An agent session (model only, no helper): closed → agent live activity → approval pop-up → open → back.
        log.info("autoOpenClose agents")
        self.model.agents.apply(AgentEvent(agent: DemoData.agent, kind: .working, session: "measure", project: "notchpod", tool: "Edit", detail: "Island.swift"), now: Date())
        self.agents.refresh(); try? await Task.sleep(for: .seconds(1.2))
        self.model.agents.apply(AgentEvent(agent: DemoData.agent, kind: .approval, session: "measure", project: "notchpod", tool: "Bash", detail: "swift test"), now: Date())
        self.agents.refresh(); self.show(Wing(symbol: "sparkle", label: "notchpod", value: "Approve?", tint: .orange, seconds: 3))
        try? await Task.sleep(for: .seconds(1.2))
        self.primary?.send(.click); try? await Task.sleep(for: .seconds(1.2))   // approval pop-up → open
        self.primary?.forceClose(); try? await Task.sleep(for: .seconds(1.2))
        self.model.agents = AgentBoard(); self.agents.refresh(); try? await Task.sleep(for: .seconds(1.2))
        for _ in 0..<2 {
          self.clipShelf.show(); try? await Task.sleep(for: .seconds(1.2))
          self.clipShelf.hide(); try? await Task.sleep(for: .seconds(0.8))
        }
      }
      log.info("autoOpenClose done n=\(n, privacy: .public)")
    }
  }

  /// Test hook (`-sweepDemo YES`): a pointer sweep along the closed notch's snow edge, fed straight to the decorations
  /// (the real pointer is never moved), for close-up captures of the dent and the flakes.
  private func sweepDemo() {
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(7))   // after the launch pop-up has gone
      guard let self, let island = self.primary, let decor = island.decor else { return }
      let l = island.model.layout, y = l.screen.frame.maxY - l.core.height - 3
      log.info("sweepDemo start")
      try? FileManager.default.removeItem(atPath: NSTemporaryDirectory() + "sweepDemo")
      for i in 0...36 { decor.pointer(CGPoint(x: l.core.midX - 60 + CGFloat(i) * 3.3, y: y)); try? await Task.sleep(for: .milliseconds(11)) }
      decor.pointer(CGPoint(x: l.core.midX, y: y - 400))
      log.info("sweepDemo end")
      FileManager.default.createFile(atPath: NSTemporaryDirectory() + "sweepDemo", contents: nil)   // a capture script waits for this
    }
  }

  /// Test hook (`-sleighDemo YES`): the sleigh's swoop, then the swoop with a present, 12 s apart, instead of waiting for its interval.
  private func sleighDemo() {
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(6))
      for present in [false, true] {
        Decor.demoPresent = present
        self?.primary?.decor?.burst(.interval(.sleigh))
        try? await Task.sleep(for: .seconds(12))
      }
    }
  }

  /// Test hook (`-popupDemo YES`): a volume pop-up, then a song pop-up, each announced by a marker file a capture
  /// script waits for (close-ups of pop-ups with a theme on).
  private func popupDemo() {
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(7))
      guard let self else { return }
      let mark = NSTemporaryDirectory() + "popupDemo"
      let steps: [() -> Void] = [
        { self.show(Wing(symbol: "speaker.wave.2.fill", label: "Volume", value: "50 %", seconds: 3, level: 0.5)) },
        { self.show(Wing(symbol: "sparkle", label: "appstore", value: "Using a long tool name", seconds: 3, kind: .agent)) },   // a wide wing
        { self.primary?.setCompact(.music) },
        { self.primary?.setCompact(.timer) },
      ]
      for (i, step) in steps.enumerated() {
        try? FileManager.default.removeItem(atPath: mark)
        step()
        FileManager.default.createFile(atPath: mark, contents: Data("\(i)".utf8))
        try? await Task.sleep(for: .seconds(4))
        if i >= 2 { self.primary?.setCompact(nil); try? await Task.sleep(for: .seconds(1)) }
      }
      try? FileManager.default.removeItem(atPath: mark)
    }
  }

  /// Test hook (`-memoryProbe YES`): logs the footprint while the island opens and while Settings (every page) and the
  /// tour are hosted in windows placed far off every display (nothing appears on screen).
  private func memoryProbe() {
    @Sendable func mb() -> Int {
      var info = task_vm_info_data_t(); var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
      _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
      return Int(info.phys_footprint / 1_048_576)
    }
    Task { [weak self] in
      guard let self else { return }
      var peak = 0
      @MainActor func note(_ what: String) { let m = mb(); peak = max(peak, m); log.info("memory \(what, privacy: .public) \(m, privacy: .public) MB") }
      try? await Task.sleep(for: .seconds(2)); note("idle")
      self.primary?.open(); for _ in 0..<6 { try? await Task.sleep(for: .seconds(0.25)); note("island open") }
      self.primary?.forceClose(); try? await Task.sleep(for: .seconds(1)); note("closed")
      let off = { (w: NSWindow) in w.setFrameOrigin(CGPoint(x: -30_000, y: -30_000)); w.orderFront(nil) }
      var bare: NSWindow? = Self.window(title: "probe", view: Text("Hello").frame(width: 880, height: 640)); off(bare!)
      for _ in 0..<3 { try? await Task.sleep(for: .seconds(0.3)); note("bare window + text") }
      bare?.close(); bare = nil; try? await Task.sleep(for: .seconds(1)); note("bare closed")
      let parts: [(String, AnyView)] = [
        ("tour background", AnyView(TourBackground())),
        ("wallpaper", AnyView(Wallpaper())),
        ("stage shadowed", AnyView(Color.blue.frame(width: 700, height: 340).clipShape(RoundedRectangle(cornerRadius: 22)).shadow(color: .black.opacity(0.25), radius: 20, y: 10))),
        ("brand button", AnyView(Button("Continue") {}.buttonStyle(BrandButtonStyle(prominent: true, wide: true)))),
        ("welcome stage", AnyView(TourStage(page: .welcome, app: nil).environment(\.demoVisible, false))),
      ]
      for (name, v) in parts {
        var w: NSWindow? = Self.window(title: "probe", view: v.frame(width: 780, height: 660)); off(w!)
        for _ in 0..<2 { try? await Task.sleep(for: .seconds(0.4)); note(name) }
        w?.close(); w = nil; try? await Task.sleep(for: .seconds(1.5)); note("closed")
      }

      var sw: NSWindow? = Self.window(title: "probe", view: SettingsView(app: self)); off(sw!)
      for p in SettingsPage.allCases { SettingsState.shared.page = p; try? await Task.sleep(for: .seconds(0.3)); note("settings \(p.rawValue)") }
      sw?.close(); sw?.contentViewController = nil; sw = nil
      var tw: NSWindow? = Self.window(title: "probe", view: TourView(app: self, tour: self.tour)); off(tw!)
      for p in TourPage.allCases { self.tour.page = p; try? await Task.sleep(for: .seconds(0.3)); note("tour \(p)") }
      tw?.close(); tw?.contentViewController = nil; tw = nil
      try? await Task.sleep(for: .seconds(3)); note("after")
      malloc_zone_pressure_relief(nil, 0)
      try? await Task.sleep(for: .seconds(2)); note("after pressure relief")
      try? await Task.sleep(for: .seconds(10)); note("after 15 s")
      log.info("memory windows alive=\(NSApp.windows.map { "\(type(of: $0)):\($0.title):\($0.isVisible)" }.joined(separator: ","), privacy: .public)")
      log.info("memory peak \(peak, privacy: .public) MB")
    }
  }
  #endif

  // MARK: Panels + self-heal

  private var primary: IslandController? { islands.first }

  private func screenInfos() -> [ScreenInfo] {
    NSScreen.screens.map { s in
      let id = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
      return ScreenInfo(id: id, frame: s.frame, visibleFrame: s.visibleFrame, safeAreaTop: s.safeAreaInsets.top,
                        auxLeftWidth: s.auxiliaryTopLeftArea?.width, auxRightWidth: s.auxiliaryTopRightArea?.width,
                        isBuiltin: CGDisplayIsBuiltin(id) != 0, uuid: Self.displayUUID(id))
    }
  }

  /// Stable across reconnects and reboots (the display id is not): what Settings › Displays remembers a display by.
  static func displayUUID(_ id: CGDirectDisplayID) -> String {
    guard let u = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return "" }
    return CFUUIDCreateString(nil, u) as String
  }

  /// Connected displays with their Settings › Displays mode, including the ones that are off (the Displays page lists them).
  func displays() -> [(screen: ScreenInfo, mode: DisplayMode)] {
    let all = screenInfos()
    return all.map { ($0, prefs.displayMode($0, among: all)) }
  }

  func config(for s: ScreenInfo, mode: DisplayMode) -> IslandConfig {
    let notchH = s.notchRect?.height ?? max(s.menuBarHeight, IslandLayout.fallbackHeight)
    return IslandConfig(openSize: prefs.size.openSize(for: prefs.layout, notchHeight: notchH), wingStyle: prefs.wingStyle,
                        islandMac: prefs.islandMacActive, restPill: mode == .show)
  }

  private func expectedLayouts() -> [IslandLayout] {
    displays().filter { $0.mode != .off }.map { IslandLayout(screen: $0.screen, config: config(for: $0.screen, mode: $0.mode)) }
  }

  private func rebuild(reason: String) {
    islands.forEach { $0.tearDown() }
    islands = displays().filter { $0.mode != .off }.map { s, mode in
      let layout = IslandLayout(screen: s, config: config(for: s, mode: mode))
      log.info("""
        panel screen=\(s.id, privacy: .public) builtin=\(s.isBuiltin, privacy: .public) mode=\(mode.rawValue, privacy: .public) notch=\(layout.hasNotch, privacy: .public) \
        core=\(NSStringFromRect(layout.core), privacy: .public) menubar=\(s.menuBarHeight, privacy: .public) \
        window=\(NSStringFromRect(layout.panelFrame), privacy: .public) reason=\(reason, privacy: .public)
        """)
      let c = IslandController(layout: layout, mode: mode, app: model, actions: actions)
      c.onOpen = { [weak self] in self?.islandOpened() }
      c.onNear = { [weak self] in self?.armDecorPointer() }
      c.onSwipeSideways = { [weak self] s in self?.skip(s) }
      c.onGesture = { [weak self] s in self?.model.lastGesture = s; self?.model.lastGestureAt = Date() }
      c.onDrop = { [weak self] urls, t in self?.dropped(urls, t) }
      c.onMenu = { [weak self] e, v in self?.contextMenu(e, v) }
      return c
    }
    refreshCompact()
    updateExceptions()
    if let a = model.artwork { artworkChanged(a) }
  }

  private func handle(_ t: SelfHeal.Trigger) {
    log.info("system \(t.rawValue, privacy: .public)")
    if t == .screensDidSleep || t == .screensDidWake { displaysAsleep = t == .screensDidSleep; updateThemeTimer() }
    if t == .didWake { accessories.refresh() }
    switch SelfHeal.response(to: t) {
    case .ignore: break
    case .pause: heal?.cancel(); islands.forEach { $0.forceClose() }
    case .rebuild(let debounce, let recheck):
      heal?.cancel()
      heal = Task { [weak self] in
        try? await Task.sleep(for: .seconds(debounce))
        guard !Task.isCancelled, let self else { return }
        self.rebuild(reason: t.rawValue)
        if t == .unlocked { self.wing(.unlock, unlockWing) }   // after the rebuild, so the new panels show it
        try? await Task.sleep(for: .seconds(recheck))   // one re-check, not a poll
        guard !Task.isCancelled else { return }
        let closed = self.islands.filter { $0.model.displayed == .closed && !$0.hidden }
        guard closed.count == self.islands.count else { return }   // someone is using it: it's visibly fine
        let sick = SelfHeal.needsRebuild(expected: self.expectedLayouts(), closedPanels: closed.map(\.status))
        log.info("heal recheck after \(t.rawValue, privacy: .public) needsRebuild=\(sick, privacy: .public)")
        if sick { self.rebuild(reason: "recheck") }
      }
    }
  }

  private func observeSystem() {
    let ws = NSWorkspace.shared.notificationCenter, nc = NotificationCenter.default
    let map: [(NotificationCenter, Notification.Name, SelfHeal.Trigger)] = [
      (ws, NSWorkspace.didWakeNotification, .didWake), (ws, NSWorkspace.screensDidWakeNotification, .screensDidWake),
      (ws, NSWorkspace.willSleepNotification, .willSleep), (ws, NSWorkspace.screensDidSleepNotification, .screensDidSleep),
      (ws, NSWorkspace.sessionDidBecomeActiveNotification, .sessionActive), (ws, NSWorkspace.sessionDidResignActiveNotification, .sessionResigned),
      (nc, NSApplication.didChangeScreenParametersNotification, .screenParametersChanged),
    ]
    for (center, name, trigger) in map {
      observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.handle(trigger) }
      }))
    }
    // Low Power Mode and Reduce Motion pause a theme's interval timer.
    observers.append((nc, nc.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.updateThemeTimer() }
    }))
    observers.append((ws, ws.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.updateThemeTimer() }
    }))
    // Re-check the frontmost app and "fills the screen" on every app switch and Space change (events, no
    // polling), plus one re-check after the full-screen animation has finished.
    for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
      observers.append((ws, ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.updateExceptions(); self?.recheckFullScreenSoon() }
      }))
    }
  }

  private func updateExceptions() {
    let front = NSWorkspace.shared.frontmostApplication
    let hide = prefs.exceptions.hidesIsland(frontmost: front?.bundleIdentifier)
    islands.forEach { $0.setHidden(hide) }
    let filled = prefs.quietFullScreen ? filledDisplays(frontPID: front?.processIdentifier) : []
    let changed = islands.contains { $0.quiet != filled.contains($0.model.layout.screen.id) }
    islands.forEach { $0.setQuiet(filled.contains($0.model.layout.screen.id)) }
    if changed { log.info("full screen quiet displays=\(filled.sorted(), privacy: .public)") }
    updateThemeTimer()
  }

  // MARK: Theme motion: interval bursts (sleigh, train, ornaments), Live motion, the pointer near the decorations

  private var themeSchedules: [(burst: IntervalBurst, schedule: IntervalSchedule)] = []
  private var themeTimer: Task<Void, Never>?
  private var displaysAsleep = false
  private var screenLocked = false
  private var decorPointer: Any?

  private var burstConditions: BurstConditions {
    BurstConditions(displayAsleep: displaysAsleep, fullScreen: primary?.quiet ?? false, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
                    reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || prefs.motion == .off, hidden: primary?.hidden ?? false,
                    locked: screenLocked)
  }

  /// One coarse one-shot sleep until the next burst, only for looks that need it and only while nothing pauses it.
  /// Re-run on every change of a pause condition (all events, no polling). Also turns Live motion and the pointer
  /// monitor on or off.
  private func updateThemeTimer() {
    let c = burstConditions, now = ProcessInfo.processInfo.systemUptime
    // Live motion: only while nothing pauses it (display asleep, locked, full screen, Low Power, Reduce Motion)
    let live = prefs.themeMotion.ambient && c.allowsMotion
    islands.forEach { $0.decor?.setAmbient(live) }
    updateDecorPointer()
    let bursts = prefs.themeMotion.intervals ? prefs.theme.bursts : []
    if themeSchedules.map(\.burst) != bursts {
      themeSchedules = bursts.map { b in (b, IntervalSchedule(interval: Self.jittered(b))) }
    }
    for i in themeSchedules.indices { themeSchedules[i].schedule.update(c, now: now) }
    themeTimer?.cancel(); themeTimer = nil
    guard let due = themeSchedules.compactMap(\.schedule.due).min() else { return }
    themeTimer = Task { [weak self] in
      try? await Task.sleep(for: .seconds(max(1, due - now)))
      guard !Task.isCancelled, let self else { return }
      let t = ProcessInfo.processInfo.systemUptime, c = self.burstConditions
      if let i = self.themeSchedules.indices.first(where: { (self.themeSchedules[$0].schedule.due ?? .infinity) <= t + 0.5 }) {
        let b = self.themeSchedules[i].burst
        if self.themeSchedules[i].schedule.fire(now: t, c) {
          self.islands.forEach { $0.decor?.burst(.interval(b.kind)) }
          if b.jitter > 0 { self.themeSchedules[i].schedule = IntervalSchedule(interval: Self.jittered(b)); self.themeSchedules[i].schedule.update(c, now: t) }
          for j in self.themeSchedules.indices where j != i { self.themeSchedules[j].schedule.keepClear(of: t, gap: 90) }
        }
      }
      self.updateThemeTimer()
    }
  }
  private static func jittered(_ b: IntervalBurst) -> Double { b.interval + Double.random(in: -b.jitter...max(-b.jitter, b.jitter)) }

  /// The decorations' hover reactions read the pointer from a global mouse-moved monitor: no Accessibility, no clicks
  /// taken. It exists only while the pointer is near a themed island: armed when the pointer reaches the island (hover
  /// or open), removed by its first event away from every island's decorations. Nothing runs while the mouse is still.
  private var decorsAllowed: Bool {
    islands.contains { $0.decor != nil && !$0.hidden && !$0.quiet } && !screenLocked && !displaysAsleep
      && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
  }
  private func updateDecorPointer() { if !decorsAllowed { disarmDecorPointer() } }
  func armDecorPointer() {
    guard decorPointer == nil, decorsAllowed else { return }
    log.info("theme pointer armed")
    decorPointer = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in   // energy-ok: only while the pointer is near a themed island; removes itself when it leaves
      MainActor.assumeIsolated {
        guard let self else { return }
        let p = NSEvent.mouseLocation   // energy-ok: read per mouse move, only while near a themed island
        var near = false
        for i in self.islands { if i.decor?.pointer(p) == true { near = true } }
        if !near { self.disarmDecorPointer() }
      }
    }
  }
  private func disarmDecorPointer() { if let m = decorPointer { NSEvent.removeMonitor(m); decorPointer = nil; log.info("theme pointer disarmed") } }

  /// A festive look colours the open island's accents and gives songs without artwork a picture.
  private func themeOpenState() {
    model.themeAccent = Scenes.accent(prefs.theme).map { NSColor(srgbRed: $0.0 / 255, green: $0.1 / 255, blue: $0.2 / 255, alpha: 1) }
    model.themeArtwork = prefs.theme.festive ? Scenes.artwork(prefs.theme, art: Decor.art(2)).map { NSImage(cgImage: $0, size: NSSize(width: 100, height: 100)) } : nil
  }

  /// Aurora and Dot glyph take the album's colours.
  private func artworkChanged(_ img: NSImage?) {
    let p = img.flatMap(ArtworkTint.palette)
    islands.forEach { $0.decor?.setPalette(p) }
  }

  /// Displays where the frontmost app's top window covers the whole screen (window bounds and owners only:
  /// no titles, no screen recording, no permission). One CGWindowList read per app switch / Space change.
  private func filledDisplays(frontPID: pid_t?) -> Set<CGDirectDisplayID> {
    guard let frontPID, frontPID != getpid(),
          let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }   // energy-ok: one read per app switch / Space change / song change, never on a timer
    let windows = list.compactMap { w -> FullScreenCover.Window? in
      guard let pid = w[kCGWindowOwnerPID as String] as? Int32, let layer = w[kCGWindowLayer as String] as? Int,
            let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b as CFDictionary) else { return nil }
      return .init(pid: pid, layer: layer, bounds: r)
    }
    return Set(islands.map(\.model.layout.screen).filter {
      FullScreenCover.covers(display: CGDisplayBounds($0.id), frontPID: frontPID, windows: windows, topInset: $0.safeAreaTop)
    }.map(\.id))
  }

  private var fullScreenRecheck: Task<Void, Never>?
  private func recheckFullScreenSoon() {
    guard prefs.quietFullScreen else { return }
    fullScreenRecheck?.cancel()
    fullScreenRecheck = Task { [weak self] in   // one-shot after the ~0.7 s full-screen slide, not a poll
      try? await Task.sleep(for: .seconds(0.9)); guard !Task.isCancelled else { return }
      self?.updateExceptions()
    }
  }

  // MARK: Settings changes

  private func prefsChanged(_ c: Prefs.Change) {
    switch c {
    case .geometry:
      // Debounced: a slider or a reorder can fire several changes in a row; the panels are rebuilt once.
      rebuildSoon?.cancel()
      rebuildSoon = Task { [weak self] in
        try? await Task.sleep(for: .milliseconds(120)); guard !Task.isCancelled else { return }
        self?.rebuild(reason: "settings")
      }
    case .look: islands.forEach { $0.root.setLook(prefs.look) }
    case .theme:
      islands.forEach { $0.setTheme(prefs.theme) }
      if !prefs.theme.decorated { Decor.dropArt() }
      if let a = model.artwork { artworkChanged(a) }
      themeOpenState()
      updateThemeTimer()
    case .other: refreshCompact(); updateThemeTimer()   // Motion › Off pauses a theme's timer too
    case .exceptions: updateExceptions()
    case .menuBar: updateStatusItem()
    case .sources, .clipboard, .calendar, .pocket, .agents, .downloads: applyFeatures()
    }
  }

  /// Starts or stops the optional sources so that only switched-on features cost anything.
  private func applyFeatures() {
    if prefs.wingOn(.bluetooth) { bluetooth.start() } else { bluetooth.stop() }
    if prefs.wingOn(.accessories) { accessories.start() } else { accessories.stop() }
    if prefs.hotspotOn { hotspot.start() } else { hotspot.stop(); if model.hotspot { model.hotspot = false; refreshCompact() } }
    if prefs.captureOn { capture.start() } else { capture.stop(); if model.capture.active { model.capture = .idle; refreshCompact() } }
    model.bluetoothAccess = prefs.wingOn(.bluetooth) ? .allowed : .notAsked
    if prefs.clipboardOn { clipboard.start() } else { clipboard.stop() }   // the shelf panel is built on first use (~5 MB saved at idle)
    if prefs.clipboardOn && prefs.clipboardHotkey { hotkey.register { [weak self] in self?.clipShelf.toggle() } } else { hotkey.unregister() }
    if prefs.calendarOn { calendar.start(ask: true) } else { calendar.stop() }
    pointer.shakeEnabled = prefs.shakeToPocket
    pointer.sensitivity = prefs.shakeSensitivity
    pointer.update(needed: prefs.shakeToPocket || prefs.clipboardOn)
    if music.browser.enabled { music.browser.start() } else { music.browser.stop() }
    agents.update()
    downloads.update(on: prefs.downloadsOn)
  }

  // MARK: Event sources -> wings, compact

  /// Every pop-up comes through here: Settings › Displays › "Pop-ups appear on" picks the islands; each island's
  /// full-screen quiet still decides for itself.
  func show(_ w: Wing) {
    let p = NSEvent.mouseLocation   // energy-ok: read once per pop-up, never on a timer
    let slots = islands.map { PopupTarget.Island(frame: $0.model.layout.screen.frame, isBuiltin: $0.model.layout.screen.isBuiltin, mode: $0.mode) }
    let to = prefs.popupTarget.targets(slots, pointer: p)
    if islands.count > 1 { log.info("popup \(w.kind.rawValue, privacy: .public) -> displays=\(to.map { self.islands[$0].model.layout.screen.id }, privacy: .public)") }
    for i in to { islands[i].show(w) }
    if w.kind.themeEvent { for i in themeSchedules.indices { themeSchedules[i].schedule.played(now: ProcessInfo.processInfo.systemUptime) } }
  }

  private func wing(_ k: WingKind, _ w: Wing) { if prefs.wingOn(k) { show(w) } }

  private func wireSources() {
    power.onChange = { [weak self] old, now in
      self?.model.power = now
      if let w = PowerSnapshot.wing(from: old, to: now) { self?.wing(.battery, w) }
      // Accessory batteries have no change event: re-read on plug / unplug (not on every on-AC power tick; no timer).
      if old?.onAC != now.onAC { self?.accessories.refresh() }
    }
    #if DEBUG
    power.probe = UserDefaults.standard.bool(forKey: "probe")
    #endif
    power.start()
    volume.onChange = { [weak self] old, now in
      self?.model.volume = now
      if let w = VolumeReading.wing(from: old, to: now) { self?.wing(.volume, w) }
    }
    volume.start()
    hotspot.onChange = { [weak self] on in self?.model.hotspot = on; self?.refreshCompact() }
    capture.ownCameraRunning = { MirrorCamera.shared.isRunning }
    capture.onChange = { [weak self] old, now in
      guard let self else { return }
      self.model.capture = now
      if let w = CaptureState.wing(from: old, to: now) { self.show(w) }
      self.refreshCompact()
    }
    accessories.onWing = { [weak self] w in self?.wing(.accessories, w) }
    bluetooth.onWing = { [weak self] w, name in
      guard let self else { return }
      // A mouse or keyboard that reports its battery gets the accessory pop-up (ring + %): give it a moment to arrive.
      guard self.prefs.wingOn(.accessories), ["keyboard", "computermouse"].contains(w.symbol) else { self.wing(.bluetooth, w); return }
      Task { [weak self] in
        try? await Task.sleep(for: .seconds(1.5))
        guard let self, Date().timeIntervalSince(self.accessories.shownAt[name] ?? .distantPast) > 5 else { return }   // same device, matched by its full name
        self.wing(.bluetooth, w)
      }
    }
    bluetooth.onUpdate = { [weak self] shown, new in self?.islands.forEach { $0.update(shown, to: new) } }
    distributed.onNote = { [weak self] name, userInfo in self?.distributed(name, userInfo) }
    #if DEBUG
    distributed.start(probe: UserDefaults.standard.bool(forKey: "probe"))
    #else
    distributed.start(probe: false)
    #endif
    music.onArtwork = { [weak self] img in self?.artworkChanged(img) }
    music.onChange = { [weak self] old, now in
      guard let self else { return }
      // While the closed island shows music (artwork + bars), a new song cross-fades there: no text pop-up.
      let compactMusic = self.prefs.idleView == .auto || self.prefs.idleView == .music
      // A video starting / pausing is also when a browser tends to enter or leave its full screen.
      if old?.playing != now.playing || old?.title != now.title { self.updateExceptions() }
      if !(compactMusic && (now.playing || old?.playing == true)), let w = NowPlaying.wing(from: old, to: now) { self.wing(.nowPlaying, w) }
      self.refreshCompact()
    }
    music.start()
    calendar.onHeadline = { [weak self] in self?.refreshCompact() }
    pointer.onClick = { [weak self] in self?.clipboard.check() }
    pointer.onShake = { [weak self] p in self?.pocket.show(at: p) }
    pointer.onFileDragEnded = { [weak self] in self?.pocket.dragEnded() }
    clipShelf.openSettings = { [weak self] in self?.showSettings(.clipboard) }
    agents.onWing = { [weak self] w in self?.show(w) }
    AgentFiles.refreshPaths()   // the app moved: point our hook entries at this copy's helper
    agents.onChange = { [weak self] in self?.refreshCompact() }
    downloads.onChange = { [weak self] in self?.refreshCompact() }
    downloads.onFinished = { [weak self] name in
      guard let self, self.prefs.downloadsDoneWing else { return }
      self.show(Wing(symbol: "arrow.down.circle.fill", label: "Downloaded", value: String(name.prefix(14)) + (name.count > 14 ? "…" : ""), tint: .green, seconds: 2.5, kind: .downloads))
    }
  }

  private func distributed(_ name: String, _ userInfo: [String: String]?) {
    switch name {
    case DistributedSource.music, DistributedSource.spotify: music.note(name, userInfo)
    case DistributedSource.focusOn, DistributedSource.focusOff, DistributedSource.focusChanged:
      if !prefs.focusSeen { prefs.focusSeen = true }   // honest: the option appears once macOS has really told us
      guard name != DistributedSource.focusChanged else { return }
      let on = name == DistributedSource.focusOn
      model.focusOn = on
      wing(.focus, focusWing(on: on))
    case DistributedSource.locked: handle(.locked); lock(true)
    case DistributedSource.unlocked: handle(.unlocked); lock(false)
    #if DEBUG
    case DistributedSource.probe:
      show(Wing(symbol: "checkmark.seal", label: "Probe", value: "\(userInfo?.count ?? 0) keys", seconds: 1))
    #endif
    default: break
    }
  }

  /// What the closed notch shows at rest (timer > music > next event, by the idle-view choice).
  func refreshCompact() {
    let (active, urgent) = model.live(idle: prefs.idleView)
    livePair = LivePair.arrange(active, urgent: urgent, previous: livePair)
    islands.forEach { $0.setLive(livePair) }
    // A paused song stays (bars frozen) for a short grace, then the plain notch: one one-shot, no timer.
    pauseGrace?.cancel(); pauseGrace = nil
    if let at = MusicPresence.nextChange(playing: model.isPlaying, pausedAt: model.pausedAt, now: Date()) {
      pauseGrace = Task { [weak self] in
        try? await Task.sleep(for: .seconds(at.timeIntervalSinceNow + 0.05))
        guard !Task.isCancelled else { return }
        self?.refreshCompact()
      }
    }
  }

  private func islandOpened() {
    model.cameraAccess = MirrorCamera.access   // a status read: an answer changed in System Settings shows at once
    power.read("open")          // battery % read once on open, never on a timer
    accessories.refresh()
    clipboard.check()
    music.refreshPosition()
    music.browser.check()
    if model.calendarAccess == .allowed { model.selectedDay = Date() }
  }

  private func skip(_ s: Swipe) {
    guard model.player != nil, let next = prefs.swipeSongs.next(s) else { return }
    music.send(next ? .next : .previous)
    wing(.nowPlaying, Wing(symbol: next ? "forward.fill" : "backward.fill", label: next ? "Next" : "Previous",
                           value: model.player?.rawValue ?? "", seconds: 1, kind: .music))
  }

  // MARK: Lock screen (sounds off by default; the info row is experimental)

  private func lock(_ locked: Bool) {
    screenLocked = locked; updateThemeTimer()   // Live motion and theme bursts pause behind the lock screen
    if prefs.lockSounds { NSSound(named: locked ? "Bottle" : "Pop")?.play() }   // soft built-in sounds, system volume
    guard prefs.lockRow else { lockPanel?.orderOut(nil); return }
    if locked { showLockRow() } else { lockPanel?.orderOut(nil); lockPanel = nil }
  }

  /// Public API only: a borderless panel at the shielding window level. Whether macOS shows it over the lock screen
  /// varies by macOS version, so the row is off by default.
  private func showLockRow() {
    guard let screen = NSScreen.screens.first else { return }
    let size = CGSize(width: 420, height: 44)
    let frame = CGRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - 120, width: size.width, height: size.height)
    let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    p.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) + 1)
    p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
    p.backgroundColor = .clear; p.isOpaque = false; p.ignoresMouseEvents = true
    p.contentView = NSHostingView(rootView: LockRow(app: model))
    p.orderFrontRegardless()
    lockPanel = p
    log.info("lock row shown level=\(p.level.rawValue, privacy: .public)")
  }

  // MARK: Shelf, Pocket, Convert

  private func dropped(_ urls: [URL], _ t: AppModel.DropTarget) {
    switch t {
    case .shelf:
      keep(urls)
    case .airdrop: airdrop(urls)
    }
  }

  private func keep(_ urls: [URL]) {
    let n = shelf.add(urls)
    show(n == 0 ? Wing(symbol: "exclamationmark.triangle.fill", label: "Shelf", value: "Couldn't keep", tint: .orange, seconds: 2.5, kind: .shelf)
      : Wing(symbol: "tray.and.arrow.down.fill", label: "Shelf", value: n == 1 ? "1 file" : "\(n) files", tint: .green, seconds: 1.4, kind: .shelf))
  }

  private func airdrop(_ urls: [URL]) {
    guard !urls.isEmpty, let s = NSSharingService(named: .sendViaAirDrop), s.canPerform(withItems: urls) else {
      show(Wing(symbol: "exclamationmark.triangle.fill", label: "AirDrop", value: "Unavailable", tint: .orange, kind: .shelf)); return
    }
    NSApp.activate()
    s.perform(withItems: urls)
  }

  /// Converts images to `f`, saving each copy beside its original (same base name). Needs write access to the folder:
  /// a folder the user allowed once (NSOpenPanel), like Daisywheel. Asks once per Convert, never modally, with the
  /// Pocket and island out of the way; the conversion itself runs off the main thread.
  private func convert(_ urls: [URL], _ f: ConvertFormat) {
    let images = urls.filter(ConvertFormat.canConvert)
    guard !images.isEmpty, !pocket.model.busy else { return }
    guard let folder = images.map({ $0.deletingLastPathComponent() }).first(where: { grants.covering($0) == nil }) else { convertAllowed(images, f); return }
    // Nothing waits on the answer (if macOS never shows the panel, the app stays usable; a new shake brings the Pocket back).
    islands.forEach { $0.forceClose() }
    pocket.hide()
    grants.ask(for: folder) { [weak self] _ in
      guard let self else { return }
      self.pocket.reshow()
      self.convertAllowed(images, f)   // images in folders still not allowed count as failed
    }
  }

  private func convertAllowed(_ images: [URL], _ f: ConvertFormat) {
    let allowed = images.filter { grants.covering($0.deletingLastPathComponent()) != nil }
    pocket.model.busy = true
    pocket.model.status = allowed.isEmpty ? nil : "Converting…"
    Task { [weak self] in
      let done = await Task.detached(priority: .userInitiated) {
        allowed.compactMap { u -> URL? in
          do { return try Converter.convert(u, to: f) } catch { log.error("convert failed: \(String(describing: error), privacy: .public)"); return nil }
        }
      }.value
      guard let self else { return }
      let failed = images.count - done.count
      self.pocket.model.busy = false
      self.pocket.model.status = done.isEmpty ? "Couldn't convert" : "Saved \(done.count) as \(f.title) next to the original\(done.count == 1 ? "" : "s")"
      if !done.isEmpty { self.shelf.add(done) }
      self.show(done.isEmpty
        ? Wing(symbol: "exclamationmark.triangle.fill", label: "Convert", value: "Failed", tint: .orange, seconds: 2.5, kind: .shelf)
        : Wing(symbol: "checkmark.circle.fill", label: "\(f.title) · \(done.count)", value: failed > 0 ? "\(failed) failed" : "Saved", tint: .green, seconds: 2.5, kind: .shelf))
    }
  }

  func removeGrants() { grants.removeAll() }

  // MARK: Timer

  func startTimer(_ s: Double) { model.timer.start(seconds: s, now: Date()); timerChanged() }

  private func timerChanged() {
    timerEnd?.cancel(); timerTick?.cancel()
    switch model.timer.state {
    case .running(let end): timerActivity.running(endsAt: end, total: model.timer.total)
    case .paused(let r): timerActivity.paused(remaining: r, total: model.timer.total)
    default: timerActivity.ended()
    }
    if case .running(let end) = model.timer.state {
      timerEnd = Task { [weak self] in
        try? await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow)))
        guard !Task.isCancelled, let self else { return }
        if self.model.timer.tick(now: Date()) { self.timerFinished() }
      }
    }
    tickIfNeeded()
  }

  /// One tick a second for the compact countdown / stopwatch, only while one of them runs (no clock otherwise).
  private func tickIfNeeded() {
    timerTick?.cancel(); timerTick = nil
    let timerRuns: Bool = { if case .running = model.timer.state { true } else { false } }()
    if timerRuns || model.stopwatch.isRunning {
      timerTick = Task { [weak self] in
        while !Task.isCancelled {
          try? await Task.sleep(for: .seconds(1))
          self?.model.tick = Date()
        }
      }
    }
    refreshCompact()
  }

  private func timerFinished() {
    if prefs.timerSound { TimerSound.play(prefs.timerSoundName) }
    show(Wing(symbol: Scenes.doneSymbol(prefs.theme) ?? "timer", label: "Timer", value: "Done", tint: .green, seconds: 4, kind: .timerDone))
    timerChanged()
    // "Done" stays beside the notch for a moment, then the notch goes back to rest.
    timerEnd = Task { [weak self] in
      try? await Task.sleep(for: .seconds(8))
      guard !Task.isCancelled, let self, self.model.timer.state == .finished else { return }
      self.model.timer.dismiss(); self.timerChanged()
    }
  }

  // MARK: Actions

  private func wireActions() {
    let a = actions
    a.playPause = { [weak self] in self?.music.send(.playPause) }
    a.next = { [weak self] in self?.music.send(.next) }
    a.previous = { [weak self] in self?.music.send(.previous) }
    a.openPlayer = { [weak self] in self?.music.openPlayer() }
    a.seek = { [weak self] t in self?.music.seek(to: t) }
    a.settings = { [weak self] p in self?.showSettings(p) }
    a.timerStart = { [weak self] s in self?.startTimer(s) }
    a.timerToggle = { [weak self] in
      guard let self else { return }
      if case .paused = self.model.timer.state { self.model.timer.resume(now: Date()) } else { self.model.timer.pause(now: Date()) }
      self.timerChanged()
    }
    a.timerAdd = { [weak self] in self?.model.timer.add(60, now: Date()); self?.timerChanged() }
    a.timerCancel = { [weak self] in self?.model.timer.cancel(); self?.timerChanged() }
    a.recognize = { [weak self] in self?.recognize() }
    a.stopwatchToggle = { [weak self] in self?.model.stopwatch.toggle(now: Date()); self?.tickIfNeeded() }
    a.stopwatchReset = { [weak self] in self?.model.stopwatch.reset(); self?.tickIfNeeded() }
    a.copyText = { [weak self] t in
      NSPasteboard.general.clearContents(); NSPasteboard.general.setString(t, forType: .string)
      self?.show(Wing(symbol: "doc.on.doc.fill", label: "Copied", value: String(t.prefix(12)), seconds: 1.2, kind: .clipboard))
    }
    a.shelfRemove = { [weak self] f in self?.shelf.remove(f.url.path) }
    a.shelfClear = { [weak self] in self?.shelf.clear() }
    a.shelfAirDrop = { [weak self] u in self?.airdrop(u) }
    a.shelfReveal = { u in NSWorkspace.shared.activateFileViewerSelecting([u]) }
    a.shelfOpen = { u in NSWorkspace.shared.open(u) }
    a.convert = { [weak self] u, f in self?.convert(u, f) }
    a.copyClip = { [weak self] c in self?.clipboard.copy(c); self?.show(Wing(symbol: "doc.on.doc.fill", label: "Copied", value: "⌘V", seconds: 1.2, kind: .clipboard)) }
    a.pinClip = { [weak self] c in self?.clipboard.pin(c) }
    a.deleteClip = { [weak self] c in self?.clipboard.delete(c) }
    a.showClipboard = { [weak self] in self?.islands.forEach { $0.forceClose() }; self?.clipShelf.show() }
    a.enableClipboard = { [weak self] in self?.prefs.clipboardOn = true; self?.clipboard.check() }
    a.enableCalendar = { [weak self] in
      guard let self else { return }
      if self.model.calendarAccess == .denied { Self.openPrivacy("Privacy_Calendars") } else { self.prefs.calendarOn = true }
    }
    a.agentAnswer = { [weak self] s, allow in self?.agents.answer(s, allow: allow) }
    a.agentDismiss = { [weak self] s in self?.agents.dismiss(s) }
    a.agentMute = { [weak self] p in self?.agents.mute(p) }
    a.agentClear = { [weak self] in self?.agents.clearFinished() }
    a.notesChanged = { [weak self] t in self?.notes.typed(t) }
    a.noteEdit = { [weak self] change in self?.notes.edit(change) }
    a.noteDelete = { [weak self] id in self?.notes.delete([id]) }
    a.noteUndo = { [weak self] in self?.notes.undo() }
    a.noteShare = { AppleNotes.send($0) }
    a.notesClosed = { [weak self] in self?.notes.islandClosed() }
    a.enableDownloads = { [weak self] in
      guard let self else { return }
      self.islands.forEach { $0.forceClose() }
      if self.downloads.granted || self.downloads.ask() { self.prefs.downloadsOn = true }
    }
    a.enableMirror = { [weak self] in
      guard let self else { return }
      switch MirrorCamera.access {
      case .allowed, .denied: self.model.cameraAccess = MirrorCamera.access; self.prefs.mirrorOn = true
      default:
        self.islands.forEach { $0.forceClose() }
        MirrorCamera.ask { ok in self.model.cameraAccess = ok ? .allowed : .denied; self.prefs.mirrorOn = ok }   // macOS asks now, not before
      }
    }
    a.openCalendarApp = { if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") { NSWorkspace.shared.open(u) } }
  }

  /// "What's playing?": listens for a few seconds; the result shows on the music card and as a pop-up, then clears.
  private func recognize() {
    recognitionClear?.cancel()
    recognizer.start { [weak self] state in
      guard let self else { return }
      self.model.recognition = state
      if case .found(let title, let artist, _) = state {
        self.show(Wing(symbol: "music.note", label: String(title.prefix(14)), value: String(artist.prefix(12)), tint: .green, seconds: 3, kind: .music))
      }
      if state != .listening {
        self.recognitionClear = Task { [weak self] in
          try? await Task.sleep(for: .seconds(20)); guard !Task.isCancelled else { return }
          self?.model.recognition = .idle
        }
      }
    }
  }

  static func openPrivacy(_ anchor: String) {
    if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") { NSWorkspace.shared.open(u) }
  }

  /// Right-click (two-finger click) on the notch.
  private func contextMenu(_ e: NSEvent, _ v: NSView) {
    let m = NSMenu()
    m.addItem(withTitle: "Settings…", action: #selector(openSettingsItem), keyEquivalent: ",").target = self
    m.addItem(withTitle: "Edit Layout…", action: #selector(openLayoutItem), keyEquivalent: "").target = self
    if prefs.clipboardOn { m.addItem(withTitle: "Clipboard History", action: #selector(openClipboardItem), keyEquivalent: "").target = self }
    m.addItem(.separator())
    m.addItem(withTitle: "Quit Notchpod", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    NSMenu.popUpContextMenu(m, with: e, for: v)
  }
  @objc private func openSettingsItem() { showSettings() }
  @objc private func openLayoutItem() { showSettings(.layout) }
  @objc private func openClipboardItem() { if prefs.clipboardOn { clipShelf.show() } else { showSettings(.clipboard) } }
  func menuNeedsUpdate(_ menu: NSMenu) { clipboard.check() }

  // MARK: Windows

  func showSettings(_ page: SettingsPage? = nil) {
    islands.forEach { $0.forceClose() }
    if let page { SettingsState.shared.page = page }
    if settingsWindow == nil {
      let w = Self.window(title: "Notchpod Settings", view: SettingsView(app: self))
      w.styleMask.insert(.resizable)
      w.contentMinSize = SettingsView.minSize
      releaseOnClose(w) { [weak self] in self?.settingsWindow = nil }
      settingsWindow = w
    }
    present(settingsWindow!, size: SettingsView.size)
  }

  func showTour() {
    islands.forEach { $0.forceClose() }
    tour.restart()
    if tourWindow == nil {
      let w = Self.window(title: "Welcome to Notchpod", view: TourView(app: self, tour: tour))
      w.styleMask.insert(.fullSizeContentView)
      w.titlebarAppearsTransparent = true; w.titleVisibility = .hidden; w.isMovableByWindowBackground = true
      // Demos loop only while this window is on screen, uncovered and not minimised.
      for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification,
                   NSWindow.didDeminiaturizeNotification, NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
        NotificationCenter.default.addObserver(forName: name, object: w, queue: .main) { [weak self, weak w] n in
          let closing = n.name == NSWindow.willCloseNotification
          MainActor.assumeIsolated {
            self?.tour.visible = !closing && (w?.occlusionState.contains(.visible) ?? false) && !(w?.isMiniaturized ?? true)
          }
        }
      }
      releaseOnClose(w) { [weak self] in self?.tourWindow = nil }
      tourWindow = w
    }
    present(tourWindow!, size: TourView.size)
    tour.visible = true
  }

  func finishTour() {
    prefs.onboarded = true
    tourWindow?.close()
    show(Wing(symbol: "hand.point.up.left.fill", label: "Notchpod", value: "Ready", tint: .green, seconds: 2.5))
  }

  /// Launch at login (SMAppService, off by default: App Review 2.4.5(iii)).
  func setLaunchAtLogin(_ on: Bool) -> String? {
    do { try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister(); return nil }
    catch { return "macOS couldn't change this. Try System Settings › General › Login Items." }
  }

  /// Settings and the tour are dropped when closed and their memory handed back, so the app returns to its idle
  /// footprint (~20 MB) instead of keeping ~50 MB of window and view state around.
  private var closeObservers: [ObjectIdentifier: NSObjectProtocol] = [:]
  private func releaseOnClose(_ w: NSWindow, _ forget: @escaping @MainActor () -> Void) {
    let id = ObjectIdentifier(w)
    closeObservers[id] = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self, weak w] _ in
      MainActor.assumeIsolated {
        forget()
        // AppKit may keep a closed window object around for a while; drop its SwiftUI hierarchy now.
        DispatchQueue.main.async { w?.contentViewController = nil }
        if let o = self?.closeObservers.removeValue(forKey: id) { NotificationCenter.default.removeObserver(o) }
        Task { try? await Task.sleep(for: .seconds(1)); malloc_zone_pressure_relief(nil, 0) }
      }
    }
  }

  /// Sizes the window to its SwiftUI content first, then centres it on the screen with the pointer (centring before
  /// SwiftUI has sized the window put Daisywheel's window off-centre), then brings it to the front with the keyboard.
  private func present(_ w: NSWindow, size: CGSize) {
    w.setContentSize(size)
    let p = NSEvent.mouseLocation   // energy-ok: read once, when a window opens
    let screen = NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.main ?? NSScreen.screens.first
    if let v = screen?.visibleFrame, !w.isVisible {
      let f = w.frameRect(forContentRect: CGRect(origin: .zero, size: size))
      w.setFrameOrigin(CGPoint(x: (v.midX - f.width / 2).rounded(), y: (v.midY - f.height / 2).rounded()))
    }
    NSApp.activate()
    w.makeKeyAndOrderFront(nil)
  }

  // MARK: Menu bar item (Settings › General; hiding it never strands you: reopening the app opens Settings)

  private var statusItem: NSStatusItem?

  private func updateStatusItem() {
    guard prefs.menuBarIcon else {
      if let s = statusItem { NSStatusBar.system.removeStatusItem(s) }
      statusItem = nil; return
    }
    guard statusItem == nil else { return }
    let s = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    s.button?.image = Self.menuGlyph()
    let m = NSMenu()
    m.addItem(withTitle: "Settings…", action: #selector(openSettingsItem), keyEquivalent: ",").target = self
    m.addItem(withTitle: "Edit Layout…", action: #selector(openLayoutItem), keyEquivalent: "").target = self
    m.addItem(withTitle: "Clipboard History", action: #selector(openClipboardItem), keyEquivalent: "").target = self
    m.addItem(withTitle: "Getting Started…", action: #selector(tourItem), keyEquivalent: "").target = self
    m.addItem(.separator())
    m.addItem(withTitle: "Quit Notchpod", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    m.delegate = self
    s.menu = m
    statusItem = s
  }
  @objc private func tourItem() { showTour() }

  /// A template glyph (the system tints it). Brand: see BrandMark.swift.
  static func menuGlyph() -> NSImage { Brand.menuGlyph() }
  private static func window<V: View>(title: String, view: V) -> NSWindow {
    Decor.purgeSprites()   // a theme's pictures are painted already: its sprite cache can go while a big window is up
    let w = NSWindow(contentViewController: NSHostingController(rootView: view))
    w.title = title
    w.styleMask = [.titled, .closable, .miniaturizable]
    w.isReleasedWhenClosed = false
    return w
  }

  /// Settings ⌘, Close ⌘W and Quit ⌘Q work whenever one of our windows is key.
  private static func mainMenu() -> NSMenu {
    let main = NSMenu()
    let appItem = NSMenuItem(), app = NSMenu()
    app.addItem(withTitle: "About Notchpod", action: #selector(AppDelegate.aboutItem), keyEquivalent: "")
    app.addItem(withTitle: "Settings…", action: #selector(AppDelegate.openSettingsItem), keyEquivalent: ",")
    app.addItem(.separator())
    app.addItem(withTitle: "Quit Notchpod", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    appItem.submenu = app
    let editItem = NSMenuItem(), edit = NSMenu(title: "Edit")
    for (t, s, k) in [("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
      edit.addItem(withTitle: t, action: Selector(s), keyEquivalent: k)
    }
    editItem.submenu = edit
    let winItem = NSMenuItem(), win = NSMenu(title: "Window")
    win.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    winItem.submenu = win
    main.addItem(appItem); main.addItem(editItem); main.addItem(winItem)
    return main
  }
  @objc private func aboutItem() { showSettings(.about) }
}

#if DEBUG
// Offscreen renders of every screen for design review: `swift run Notchpod --snapshots docs/screens`.
if let i = CommandLine.arguments.firstIndex(of: "--snapshots"), i + 1 < CommandLine.arguments.count {
  NSApplication.shared.setActivationPolicy(.prohibited)
  MainActor.assumeIsolated { Snapshot.run(to: URL(fileURLWithPath: CommandLine.arguments[i + 1])) }
  exit(0)
}
#endif

signal(SIGPIPE, SIG_IGN)
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
