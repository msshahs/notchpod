import AppKit
import NotchpodCore
import SwiftUI

#if DEBUG
/// Offscreen button audit (`swift run Notchpod --snapshots <dir> --buttons`): every surface is hosted in a window far off
/// every display, each button found through the accessibility tree gets a real synthesized click (mouse down + up through
/// `NSWindow.sendEvent`, so hit testing, first-mouse and window-drag rules apply), and the action it fired is printed.
/// Nothing is ever shown on screen.
enum ButtonAudit {
  struct Hit { let surface: String; let label: String; let fired: String }

  /// Clicks the centre of `frame` (screen coordinates). A mouse-up is queued first, so a tracking loop the click starts
  /// (a window drag, a menu) gets the release instead of waiting forever.
  @MainActor static func click(_ w: NSWindow, screen frame: CGRect) {
    let p = w.convertPoint(fromScreen: CGPoint(x: frame.midX, y: frame.midY))
    func ev(_ t: NSEvent.EventType) -> NSEvent {
      NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                         context: nil, eventNumber: 0, clickCount: 1, pressure: t == .leftMouseDown ? 1 : 0)!
    }
    NSApp.postEvent(ev(.leftMouseUp), atStart: false)
    w.sendEvent(ev(.leftMouseDown))
    if let up = NSApp.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .default, dequeue: true) { w.sendEvent(up) }
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
  }

  struct Control { let label: String; let frame: CGRect; let role: NSAccessibility.Role; let enabled: Bool }

  /// Buttons (and other pressable controls) under `root`, with their screen frames.
  @MainActor static func buttons(in root: NSView) -> [Control] {
    var out: [Control] = []
    func touch(_ e: Any, _ d: Int) { for c in (e as AnyObject).accessibilityChildren?() ?? [] where d < 40 { touch(c, d + 1) } }
    touch(root, 0); RunLoop.main.run(until: Date().addingTimeInterval(0.3))   // SwiftUI builds its nodes on the first ask
    func walk(_ e: Any, depth: Int) {
      guard depth < 40 else { return }
      let o = e as AnyObject
      let role = o.accessibilityRole?() ?? nil
      if let role, [.button, .popUpButton, .menuButton, .checkBox, .radioButton, .slider, .textField, .incrementor].contains(role) {
        let label = (o.accessibilityLabel?() ?? nil) ?? (o.accessibilityTitle?() ?? nil)
        out.append(Control(label: label?.nonEmpty ?? "(no label)", frame: o.accessibilityFrame?() ?? .zero, role: role, enabled: o.isAccessibilityEnabled?() ?? true))
      }
      for c in o.accessibilityChildren?() ?? [] { walk(c, depth: depth + 1) }
    }
    walk(root, depth: 0)
    return out
  }

  @MainActor static func offscreenWindow(_ v: some View, size: CGSize, panel: NSPanel? = nil) -> (NSWindow, NSView) {
    let host = ContentHost(rootView: AnyView(v.frame(width: size.width, height: size.height)))
    host.frame = CGRect(origin: .zero, size: size)
    let w = panel ?? KeyPanel(contentRect: CGRect(x: -30_000, y: -30_000, width: size.width, height: size.height), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    w.contentView = host
    w.orderFrontRegardless()
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    return (w, host)
  }

  /// Clicks every button of `view` once, each on a freshly built view (`reset` puts the model back), and reports the
  /// action it fired, else the state it changed (`state`), else "-". Disabled, hidden (scrolled out) and menu controls
  /// are reported, not clicked.
  @MainActor static func clickAll(_ surface: String, _ view: @autoclosure () -> some View, size: CGSize, skip: Set<String> = [],
                                  skipRoles: Set<NSAccessibility.Role> = [], skipAll: String? = nil, sidebar: Set<String> = [], only: Set<String>? = nil,
                                  state: () -> String = { "" }, describe: (String, String) -> String = { "state: \($0) → \($1)" },
                                  reset: () -> Void = {}, fired: () -> String) -> [Hit] {
    var hits: [Hit] = []
    let count = { let (w, h) = offscreenWindow(view(), size: size); defer { w.orderOut(nil); w.contentView = nil }; return buttons(in: h).count }()
    for i in 0..<count {
      reset()
      let (w, host) = offscreenWindow(view(), size: size)
      defer { w.orderOut(nil); w.contentView = nil }
      let all = buttons(in: host)
      guard i < all.count else { break }
      let b = all[i]
      let visible = w.frame.insetBy(dx: -1, dy: -1).contains(CGPoint(x: b.frame.midX, y: b.frame.midY)) && host.hitTest(host.convert(w.convertPoint(fromScreen: CGPoint(x: b.frame.midX, y: b.frame.midY)), from: nil)) != nil
      if b.label == "(no label)" && !b.enabled { continue }   // scroll bar parts, not controls
      if sidebar.contains(b.label) && b.label != "(no label)" { continue }
      if let only, !only.contains(b.label) { continue }
      if let why = skipAll { hits.append(Hit(surface: surface, label: b.label, fired: "not clicked offscreen: \(why)")); continue }
      if skip.contains(b.label) || skipRoles.contains(b.role) { hits.append(Hit(surface: surface, label: b.label, fired: "not clicked offscreen: system UI or system change (manual check)")); continue }
      if [.popUpButton, .menuButton].contains(b.role) { hits.append(Hit(surface: surface, label: b.label, fired: "menu (manual check)")); continue }
      if !b.enabled { hits.append(Hit(surface: surface, label: b.label, fired: "disabled here (by design)")); continue }
      if !visible { hits.append(Hit(surface: surface, label: b.label, fired: "scrolled out of view")); continue }
      _ = fired()
      let before = state()
      modalOpened = false
      click(w, screen: b.frame)
      if modalOpened { hits.append(Hit(surface: surface, label: b.label, fired: "OPENED A MODAL PANEL (aborted)")); continue }
      let f = fired(), after = state()
      hits.append(Hit(surface: surface, label: b.label, fired: f.nonEmpty ?? (before != after ? describe(before, after) : "-")))
    }
    reset()
    return hits
  }

  // MARK: Pocket: the real PocketController panel, offscreen

  @MainActor static func pocket() -> [Hit] {
    var log: [String] = []
    let pc = PocketController(actions: .init(keep: { log.append("keep(\($0.count))") }, airdrop: { log.append("airdrop(\($0.count))") },
                                             convert: { u, f in log.append("convert(\(u.count), \(f.rawValue))") }))
    let p = pc.makePanel(CGPoint(x: -30_000, y: -30_000))
    p.setFrameOrigin(CGPoint(x: -30_000, y: -30_000)); p.alphaValue = 1; p.orderFrontRegardless()
    var hits: [Hit] = []
    // Two passes: the first click on a fresh panel (nothing key), then again after the panel took a click.
    for pass in ["first click", "second click"] {
      pc.add(["Logo.png", "Brief.pdf"].map { URL(fileURLWithPath: "/Demo/\($0)") })
      RunLoop.main.run(until: Date().addingTimeInterval(0.3))
      p.contentView?.layoutSubtreeIfNeeded()
      for name in ["Keep", "AirDrop", "Close Pocket"] {
        if !p.isVisible { p.orderFrontRegardless() }
        if pc.model.files.isEmpty { pc.add([URL(fileURLWithPath: "/Demo/Logo.png")]); RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
        guard let b = buttons(in: p.contentView!).first(where: { $0.label == name }) else { hits.append(Hit(surface: "Pocket (\(pass))", label: name, fired: "NOT FOUND")); continue }
        log = []
        let before = pc.model.files.count
        click(p, screen: b.frame)
        let closed = !p.isVisible || (before > 0 && pc.model.files.isEmpty)
        hits.append(Hit(surface: "Pocket (\(pass))", label: name, fired: (log + (closed ? ["closed"] : [])).joined(separator: " + ").nonEmpty ?? "-"))
      }
    }
    // Convert is a SwiftUI menu: it fills its items only while open on screen, so it is checked for presence and state here
    // and its items by hand on screen.
    p.orderFrontRegardless(); pc.add([URL(fileURLWithPath: "/Demo/Logo.png"), URL(fileURLWithPath: "/Demo/Brief.pdf")])
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    let menu = buttons(in: p.contentView!).first { [.popUpButton, .menuButton].contains($0.role) }
    hits.append(Hit(surface: "Pocket", label: menu?.label ?? "Convert", fired: menu == nil ? "NOT FOUND" : "menu present, enabled with an image in the Pocket"))
    // A drag that ends over the Pocket: the button is up before the drop arrives; the Pocket must stay for it.
    pc.close(); p.orderFrontRegardless(); pc.model.targeted = true; pc.dragEnded()
    hits.append(Hit(surface: "Pocket", label: "drag released over it (drop pending)", fired: p.isVisible ? "stays open" : "CLOSED (drop lost)"))
    pc.model.targeted = false; pc.dragEnded()
    hits.append(Hit(surface: "Pocket", label: "drag released elsewhere", fired: p.isVisible ? "STAYS (should close)" : "closed"))
    hits.append(Hit(surface: "Pocket", label: "window", fired: "canBecomeKey=\(p.canBecomeKey) movableByBackground=\(p.isMovableByWindowBackground) firstMouse=\(p.contentView?.subviews.first?.acceptsFirstMouse(for: nil) ?? false)"))
    p.orderOut(nil)
    return hits
  }

  /// An Actions whose every closure only records its name (nothing reaches the system).
  @MainActor static func recording(_ log: @escaping (String) -> Void, into a: Actions = Actions()) -> Actions {
    a.playPause = { log("playPause") }; a.next = { log("next") }; a.previous = { log("previous") }; a.openPlayer = { log("openPlayer") }
    a.seek = { log("seek(\(Int($0)))") }; a.settings = { log("settings(\($0?.rawValue ?? "-"))") }; a.timerStart = { log("timerStart(\(Int($0)))") }
    a.timerToggle = { log("timerToggle") }; a.timerAdd = { log("timerAdd") }; a.timerCancel = { log("timerCancel") }
    a.stopwatchToggle = { log("stopwatchToggle") }; a.stopwatchReset = { log("stopwatchReset") }; a.copyText = { log("copyText(\($0))") }
    a.recognize = { log("recognize") }; a.shelfRemove = { log("shelfRemove(\($0.url.lastPathComponent))") }; a.shelfClear = { log("shelfClear") }
    a.shelfAirDrop = { log("shelfAirDrop(\($0.count))") }; a.shelfReveal = { log("shelfReveal(\($0.lastPathComponent))") }; a.shelfOpen = { log("shelfOpen(\($0.lastPathComponent))") }
    a.convert = { u, f in log("convert(\(u.count), \(f.rawValue))") }; a.copyClip = { _ in log("copyClip") }; a.pinClip = { _ in log("pinClip") }
    a.deleteClip = { _ in log("deleteClip") }; a.showClipboard = { log("showClipboard") }; a.enableClipboard = { log("enableClipboard") }
    a.enableCalendar = { log("enableCalendar") }; a.openCalendarApp = { log("openCalendarApp") }
    a.agentAnswer = { _, allow in log("agentAnswer(\(allow.map { $0 ? "allow" : "deny" } ?? "terminal"))") }; a.agentDismiss = { _ in log("agentDismiss") }
    a.agentMute = { _ in log("agentMute") }; a.agentClear = { log("agentClear") }; a.enableDownloads = { log("enableDownloads") }
    a.notesChanged = { _ in log("notesChanged") }; a.noteEdit = { _ in log("noteEdit") }; a.noteDelete = { _ in log("noteDelete") }
    a.noteUndo = { log("noteUndo") }; a.noteShare = { _ in log("noteShare") }; a.notesClosed = { log("notesClosed") }
    a.enableMirror = { log("enableMirror") }; a.quit = { log("quit") }
    return a
  }

  /// Every widget card alone and in a row, with demo data and with an empty model (the offers), plus the notch row.
  @MainActor static func island() -> [Hit] {
    var log: [String] = []
    let a = recording { log.append($0) }
    let fired: () -> String = { defer { log = [] }; return log.joined(separator: " + ") }
    Prefs.shared.mirrorOn = false   // the camera never starts in an audit
    Prefs.shared.clipboardOn = true; Prefs.shared.songRecognition = true
    let m = DemoData.model
    var hits: [Hit] = []
    let skip: Set<String> = ["Output device", "show external playback menu"]   // the system AirPlay picker: opens a system menu (manual check)
    let state = { "mode \(m.timerMode) · calc \(m.calc.display) · notesList \(m.notesList) · clipKind \(m.clipKind.map { "\($0)" } ?? "all")" }
    // The calculator starts at "12+3" so every key visibly does something.
    let reset = { m.timerMode = .timer; m.calc = Calculator(); for ch in "12+3" { m.calc.press(Calculator.key(for: ch)!) }; m.notesList = false; m.clipKind = nil }
    for k in WidgetKind.allCases {
      hits += clickAll("Widget \(k.title)", WidgetCard(kind: k, app: m, actions: a), size: CGSize(width: k.width, height: IslandSize.rowHeight), skip: skip, state: state, reset: reset, fired: fired)
    }
    // Mirror turned on but camera never asked / denied (the camera itself never starts outside the live island).
    Prefs.shared.mirrorOn = true
    for (name, access) in [("not asked", AppModel.Access.notAsked), ("denied", .denied)] {
      let mm = AppModel(); mm.cameraAccess = access
      hits += clickAll("Widget Mirror (on, camera \(name))", WidgetCard(kind: .mirror, app: mm, actions: a), size: CGSize(width: 200, height: 150),
                       skip: ["Open Settings"], fired: fired)
    }
    Prefs.shared.mirrorOn = false
    let empty = AppModel(); Prefs.shared.clipboardOn = false
    for k in [WidgetKind.calendar, .clipboard, .agents, .downloads, .mirror] {
      hits += clickAll("Widget \(k.title) (not set up)", WidgetCard(kind: k, app: empty, actions: a), size: CGSize(width: k.width, height: IslandSize.rowHeight), skip: skip, fired: fired)
    }
    // Timer running and finished; stopwatch page.
    hits += clickAll("Widget Timer (running)", WidgetCard(kind: .timer, app: m, actions: a), size: CGSize(width: 170, height: 150), state: state,
                     reset: { m.timerMode = .timer; m.timer = CountdownTimer(); m.timer.start(seconds: 300, now: Date()) }, fired: fired)
    hits += clickAll("Widget Timer (done)", WidgetCard(kind: .timer, app: m, actions: a), size: CGSize(width: 170, height: 150),
                     reset: { m.timerMode = .timer; m.timer = CountdownTimer(); m.timer.start(seconds: 1, now: Date().addingTimeInterval(-5)); _ = m.timer.tick(now: Date()) }, fired: fired)
    hits += clickAll("Widget Timer (stopwatch)", WidgetCard(kind: .timer, app: m, actions: a), size: CGSize(width: 170, height: 150),
                     reset: { m.timer = CountdownTimer(); m.timerMode = .stopwatch; m.stopwatch = Stopwatch(); m.stopwatch.start(now: Date()) }, fired: fired)
    m.timerMode = .timer; m.stopwatch = Stopwatch()
    let l = stageLayout([.music])
    hits += clickAll("Notch row", TopRow(layout: l, app: m, actions: a).frame(height: l.core.height), size: CGSize(width: l.shape(.open).width, height: l.core.height), fired: fired)
    Prefs.shared.songRecognition = false
    return hits
  }

  /// The calculator through real key clicks: 1 2 + 3 × 4 = then Copy.
  @MainActor static func calculator() -> [Hit] {
    var log: [String] = []
    let m = AppModel(), a = recording { log.append($0) }
    let (w, host) = offscreenWindow(CalculatorWidget(app: m, actions: a).padding(12), size: CGSize(width: 180, height: 150))
    defer { w.orderOut(nil); w.contentView = nil }
    let b = buttons(in: host)
    for label in ["1", "2", "Plus", "3", "Multiply", "4", "Equals", "Copy result"] {
      if let f = b.first(where: { $0.label == label })?.frame { click(w, screen: f) }
    }
    return [Hit(surface: "Calculator", label: "12 + 3 × 4 = then Copy", fired: "display \(m.calc.display), \(log.joined(separator: " + "))")]
  }

  /// Typing into the calculator as it sits in the island's own panel: by hover (panel made key, nothing clicked) and
  /// after a click on a key. Key events go through `NSWindow.sendEvent`, as the system delivers them to a key window.
  @MainActor static func calculatorKeys() -> [Hit] {
    func typeKeys(_ w: NSWindow, _ chars: String) {
      for c in chars {
        let s = String(c)
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                 context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: s == "\r" ? 36 : 0)!
        w.sendEvent(e); RunLoop.main.run(until: Date().addingTimeInterval(0.05))
      }
    }
    var hits: [Hit] = []
    for clickFirst in [false, true] {
      var log: [String] = []
      let m = AppModel(), a = recording { log.append($0) }
      let p = NotchPanel(frame: CGRect(x: -30_000, y: -30_000, width: 180, height: 150), fullScreenSpaces: false)
      p.allowKey = true
      p.onKey = { IslandController.calculatorKey($0, app: m, actions: a, panel: p) }
      let (w, host) = offscreenWindow(CalculatorWidget(app: m, actions: a).padding(12), size: CGSize(width: 180, height: 150), panel: p)
      defer { w.orderOut(nil); w.contentView = nil }
      if clickFirst { if let f = buttons(in: host).first(where: { $0.label == "9" })?.frame { click(w, screen: f) }; typeKeys(w, "+1\r") }
      else { w.makeFirstResponder(nil); w.makeKey(); typeKeys(w, "9+1\r") }
      let line = m.calc.display
      typeKeys(w, "\u{1B}")
      hits.append(Hit(surface: "Calculator keys", label: clickFirst ? "click 9, type +1 Return, Esc" : "hover (key), type 9+1 Return, Esc",
                      fired: "display \(line) → Esc \(m.calc.display), key \(w.isKeyWindow)"))
    }
    // A full five-widget open island, keys made from key codes as the keyboard (or CGEvent) sends them.
    do {
      Prefs.shared.mirrorOn = false
      let w5: [WidgetKind] = [.music, .mirror, .notes, .timer, .calculator], l = stageLayout(w5)
      let m = AppModel(), a = recording { _ in }
      let p = NotchPanel(frame: CGRect(origin: CGPoint(x: -30_000, y: -30_000), size: l.panelFrame.size), fullScreenSpaces: false)
      p.allowKey = true
      p.onKey = { IslandController.calculatorKey($0, app: m, actions: a, panel: p) }
      let (w, _) = offscreenWindow(OpenView(model: demoIsland(l, state: .open), app: m, actions: a, widgets: w5, size: .standard), size: l.panelFrame.size, panel: p)
      defer { w.orderOut(nil); w.contentView = nil }
      w.makeFirstResponder(nil); w.makeKey()
      // Flags set explicitly: a CGEvent made with no source takes the keyboard's live modifiers (someone holding ⇧ or ⌘
      // at the Mac turns 9 into "(" or ⌘9), which is what made the on-screen digits look swallowed.
      var trace: [String] = []
      for (code, flags) in [(25, CGEventFlags()), (24, []), (18, []), (36, []), (23, []), (28, .maskShift), (22, []), (36, []), (25, .maskCommand)] as [(CGKeyCode, CGEventFlags)] {
        for down in [true, false] {
          let c = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!
          c.flags = flags
          w.sendEvent(NSEvent(cgEvent: c)!)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        trace.append("\(flags.contains(.maskShift) ? "⇧" : flags.contains(.maskCommand) ? "⌘" : "")\(code)→\(m.calc.display)")
      }
      let r = w.firstResponder.map { String(describing: type(of: $0)) } ?? "nil"
      hits.append(Hit(surface: "Calculator keys", label: "whole island, key codes 9 = 1 ⏎ 5 ⇧8 6 ⏎ ⌘9", fired: trace.joined(separator: " ") + " (responder \(r))"))
    }
    // A text field in the same panel keeps its keys: typing there never reaches the calculator.
    let m = AppModel(), a = recording { _ in }
    let p = NotchPanel(frame: CGRect(x: -30_000, y: -30_000, width: 180, height: 150), fullScreenSpaces: false)
    p.allowKey = true
    p.onKey = { IslandController.calculatorKey($0, app: m, actions: a, panel: p) }
    let (w, host) = offscreenWindow(CalculatorWidget(app: m, actions: a).padding(12), size: CGSize(width: 180, height: 150), panel: p)
    defer { w.orderOut(nil); w.contentView = nil }
    let tv = NSTextView(frame: CGRect(x: 0, y: 0, width: 50, height: 20)); host.addSubview(tv)
    w.makeKey(); w.makeFirstResponder(tv); typeKeys(w, "12")
    hits.append(Hit(surface: "Calculator keys", label: "typing in a text field", fired: "text \(tv.string), calculator \(m.calc.display)"))
    return hits
  }

  /// The real island controller on a made-up display far off screen, Notes + Calculator: the keyboard never stays with
  /// the island. Notes typed → pointer leaves → not key; Notes typed → click the calculator → digits go there, the note
  /// keeps its text; another app comes forward → not key.
  @MainActor static func islandFocus() -> [Hit] {
    Prefs.shared.layout = WidgetLayout([.notes, .calculator])
    let s = ScreenInfo(id: 9, frame: CGRect(x: -30_000, y: -30_000, width: 1512, height: 982), visibleFrame: CGRect(x: -30_000, y: -30_000, width: 1512, height: 950),
                       safeAreaTop: 32, auxLeftWidth: 663.5, auxRightWidth: 663.5, isBuiltin: true)
    let l = IslandLayout(screen: s, config: IslandConfig(openSize: Prefs.shared.size.openSize(for: Prefs.shared.layout, notchHeight: 32), wingStyle: Prefs.shared.wingStyle))
    let m = AppModel(), a = recording { _ in }
    a.notesChanged = { t in m.notes.setText(t, now: Date()) }
    let c = IslandController(layout: l, app: m, actions: a)
    defer { c.tearDown() }
    func wait(_ t: Double = 0.4) { RunLoop.main.run(until: Date().addingTimeInterval(t)) }
    func typeKeys(_ codes: [CGKeyCode]) {
      for code in codes { for down in [true, false] { let g = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!; g.flags = []; c.panel.sendEvent(NSEvent(cgEvent: g)!) } }
      wait(0.1)
    }
    func note() -> NSTextView? {
      func find(_ v: NSView) -> NSTextView? { if let t = v as? NSTextView { return t }; for s in v.subviews { if let t = find(s) { return t } }; return nil }
      return find(c.root)
    }
    func clickNote(_ tv: NSTextView) {
      let v = tv.enclosingScrollView ?? tv
      click(c.panel, screen: c.panel.convertToScreen(v.convert(v.bounds, to: nil)))
    }
    func openAndTypeNote() -> NSTextView? {
      c.send(.enter); c.send(.click); wait(0.8)
      guard let tv = note() else { return nil }
      clickNote(tv); typeKeys([0, 11])   // a b
      return tv
    }
    var hits: [Hit] = []
    do {   // A brand-new note as a person does it: one click into it on the not-yet-key panel, then type at once.
      c.send(.enter); c.send(.click); wait(0.8)
      if let tv = note() {
        let wasKey = c.panel.isKeyWindow
        clickNote(tv); typeKeys([0, 11, 8])   // a b c
        hits.append(Hit(surface: "Island focus", label: "new note: one click, type a b c", fired: "note \"\(tv.string)\" (key before click \(wasKey))"))
      }
      c.send(.exit); wait()
    }
    guard let tv = openAndTypeNote() else { return [Hit(surface: "Island focus", label: "setup", fired: "FAIL: no note editor (state \(c.model.displayed))")] }
    let typed = tv.string
    c.send(.exit); wait()
    hits.append(Hit(surface: "Island focus", label: "note typed → pointer leaves", fired: "note \"\(typed)\", key after leaving \(c.panel.isKeyWindow), responder is note \(c.panel.firstResponder === tv)"))

    _ = openAndTypeNote()
    let before = tv.string
    if let f = buttons(in: c.root).first(where: { $0.label == "9" })?.frame { click(c.panel, screen: f) }
    typeKeys([18, 23])   // 1 5
    hits.append(Hit(surface: "Island focus", label: "note typed → click calculator 9 → type 1 5", fired: "calculator \(m.calc.display), note unchanged \(tv.string == before), key \(c.panel.isKeyWindow)"))

    _ = openAndTypeNote()
    let other = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first ?? NSRunningApplication.current
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared, userInfo: [NSWorkspace.applicationUserInfoKey: other])
    wait(0.1)
    let n = tv.string
    typeKeys([0])
    hits.append(Hit(surface: "Island focus", label: "note typed → another app comes forward", fired: "key \(c.panel.isKeyWindow), keys captured \(tv.string != n)"))
    return hits
  }

  /// Every Settings page. Switches, segments and buttons are clicked where the effect stays inside the app's own
  /// settings (the audit runs unsandboxed, in its own defaults domain); pages whose controls reach the system
  /// (login item, permission prompts, agents' hook files, links) are listed, not clicked.
  @MainActor static func settings(_ pages: [SettingsPage], sidebar doSidebar: Bool) -> [Hit] {
    var log: [String] = []
    let app = AppDelegate(); app.model = DemoData.model
    _ = recording({ log.append($0) }, into: app.actions)
    let fired: () -> String = { defer { log = [] }; return log.joined(separator: " + ") }
    let d = UserDefaults.standard
    let snapshot = { () -> String in
      d.dictionaryRepresentation().filter { !$0.key.hasPrefix("NS") && !$0.key.hasPrefix("Apple") && !$0.key.hasPrefix("com.apple") }
        .map { "\($0.key)=\($0.value)" }.sorted().joined(separator: "\u{1}")
    }
    let describe = { (a: String, b: String) -> String in
      let x = Set(a.split(separator: "\u{1}")), y = Set(b.split(separator: "\u{1}"))
      let keys = Set(x.symmetricDifference(y).map { String($0.split(separator: "=").first ?? "") }).sorted()
      return "setting changed: " + keys.joined(separator: ", ")
    }
    let saved = d.dictionaryRepresentation()
    let sideEffects: [SettingsPage: String] = [
      .general: "login item, tour window, Quit", .music: "Browser music asks macOS for Apple Events", .agents: "Connect writes the agents' hook files",
      .downloads: "asks for the Downloads folder", .notes: "Mirror asks for the camera", .privacy: "opens System Settings", .about: "opens links",
    ]
    var hits: [Hit] = []
    for page in pages {
      SettingsState.shared.page = page
      // Sidebar entries are left out here (a click there switches the page); every click starts on this page again.
      let sidebar = Set(SettingsPage.allCases.map(\.title) + ["Search", "(no label)"])
      // AUDIT_H: a taller window, so rows below the fold at 640 pt are clicked too.
      let h = ProcessInfo.processInfo.environment["AUDIT_H"].flatMap(Double.init) ?? SettingsView.size.height
      hits += clickAll("Settings › \(page.title)", SettingsView(app: app), size: CGSize(width: SettingsView.size.width, height: h),
                       skip: ["Open System Settings", "Show Tour", "Quit", "Show Licences", "Play the sound"], skipAll: sideEffects[page],
                       sidebar: sidebar, state: snapshot, describe: describe, reset: { SettingsState.shared.page = page }, fired: fired)
    }
    // Sidebar: each page button opens its page.
    SettingsState.shared.page = .general
    if doSidebar { hits += clickAll("Settings sidebar", SettingsView(app: app), size: SettingsView.size, only: Set(SettingsPage.allCases.map(\.title)),
                     state: { SettingsState.shared.page.title }, reset: { SettingsState.shared.page = .general }, fired: fired) }
    for k in d.dictionaryRepresentation().keys where saved[k] == nil { d.removeObject(forKey: k) }
    for (k, v) in saved { d.set(v, forKey: k) }
    return hits
  }

  /// The tour: every page's buttons (switches that ask macOS for access are listed, not clicked).
  @MainActor static func tour() -> [Hit] {
    let app = AppDelegate(); app.model = DemoData.model
    var hits: [Hit] = []
    let t = TourModel()
    for p in TourPage.allCases {
      hits += clickAll("Tour › \(p)", TourView(app: app, tour: t), size: TourView.size, skipRoles: [.checkBox],
                       state: { "\(t.page)" }, reset: { t.page = p }, fired: { "" })
    }
    return hits
  }

  /// Menu-bar and right-click menu items: each target answers its action (the menus themselves aren't put on screen).
  @MainActor static func menus() -> [Hit] {
    let app = AppDelegate()
    return ["openSettingsItem", "openLayoutItem", "openClipboardItem", "tourItem", "aboutItem"].map { sel in
      Hit(surface: "Menu bar / notch menu", label: sel, fired: app.responds(to: NSSelectorFromString(sel)) ? "target answers" : "MISSING ACTION")
    } + [Hit(surface: "Menu bar / notch menu", label: "Quit Notchpod", fired: NSApp.responds(to: #selector(NSApplication.terminate(_:))) ? "NSApp answers terminate:" : "MISSING")]
  }

  /// Energy check offscreen (`--snapshots dir --idle`): the open island with Music (nothing playing), Timer and
  /// Calculator, idle; then a running timer behind a closed island. Prints the CPU time the process used.
  @MainActor static func idle() {
    func cpu() -> Double { var t = timespec(); clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &t); return Double(t.tv_sec) + Double(t.tv_nsec) / 1e9 }
    let w: [WidgetKind] = [.music, .timer, .calculator], l = stageLayout(w), m = AppModel()
    func measure(_ name: String, open: Bool, seconds: Double = 20) {
      // The island's own model says whether the content is on screen (closed: the cards stay built but hidden).
      let (win, _) = offscreenWindow(OpenView(model: demoIsland(l, state: open ? .open : .closed), app: m, actions: Actions(), widgets: w, size: .standard),
                                     size: l.panelFrame.size)
      RunLoop.main.run(until: Date().addingTimeInterval(3))
      let c0 = cpu(); RunLoop.main.run(until: Date().addingTimeInterval(seconds)); let c1 = cpu()
      print(String(format: "%@: %.3f s CPU over %.0f s = %.3f %%", name, c1 - c0, seconds, (c1 - c0) / seconds * 100))
      win.orderOut(nil); win.contentView = nil
    }
    measure("open island, idle (music idle, timer idle, calculator 0)", open: true)
    for ch in "12+3" { m.calc.press(Calculator.key(for: ch)!) }
    measure("open island, calculator mid-sum", open: true)
    m.timer.start(seconds: 600, now: Date())
    measure("timer running, island closed (card hidden)", open: false)
    measure("timer running, island open (1 tick/s expected)", open: true)
  }

  nonisolated(unsafe) static var modalOpened = false

  @MainActor static func run() {
    setvbuf(stdout, nil, _IOLBF, 0)
    var all: [Hit] = []
    // Safety net: a modal panel (open panel, alert) that a click starts is aborted within 0.2 s and reported.
    let guardTimer = Timer(timeInterval: 0.2, repeats: true) { _ in   // energy-ok: DEBUG audit only, not in release builds
      MainActor.assumeIsolated { if let w = NSApp.modalWindow { modalOpened = true; w.orderOut(nil); NSApp.abortModal() } }
    }
    RunLoop.main.add(guardTimer, forMode: .modalPanel)
    // As an assistive app would: SwiftUI builds its accessibility tree only once one is listening.
    for a in ["AXEnhancedUserInterface", "AXManualAccessibility"] {
      _ = NSApp.perform(Selector(("accessibilitySetValue:forAttribute:")), with: NSNumber(value: true), with: a as NSString)
    }
    // One section per process (AUDIT=…): hundreds of hosted SwiftUI trees in one process exhaust AttributeGraph.
    let section = ProcessInfo.processInfo.environment["AUDIT"] ?? "app"
    switch section {
    case "app": all += pocket() + island() + calculator() + menus()
    case "tour": all += tour()
    case "calckeys": all += calculatorKeys() + islandFocus()
    case "sidebar": all += settings([], sidebar: true)
    default: all += settings(SettingsPage.allCases.filter { "settings:\($0.rawValue)" == section }, sidebar: false)
    }
    for h in all { print("\(h.surface)\t\(h.label)\t\(h.fired)") }
  }
}
#endif
