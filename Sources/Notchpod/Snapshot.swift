import AppKit
import AVFoundation
import NotchpodCore
import SwiftUI

enum Snapshot {}

#if DEBUG
extension Snapshot {
  /// Every theme look at rest on the closed notch and under the open island, at 2× (`--snapshots dir --themes`).
  @MainActor static func themes(to dir: URL) {
    let art = Art(scale: 2), open = ShapeSize(width: 592, height: 206, topRadius: 14, bottomRadius: 30)
    let all = EverydayTheme.allCases.filter { $0 != .classic }.map(ThemeChoice.everyday) + ChristmasLook.allCases.map(ThemeChoice.christmas)
    for look in all {
      for (name, shape, size) in [("closed", ShapeSize(width: 185, height: 32, topRadius: 6, bottomRadius: 12), CGSize(width: 420, height: 110)),
                                  ("open", open, CGSize(width: 820, height: 290))] {
        let img = Decor.thumbnail(look, art: art, shape: shape, size: size, scale: 2)
        let rep = NSBitmapImageRep(cgImage: img)
        try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("theme-\(look.raw)-\(name).png"))
      }
    }
    print("theme stills written to \(dir.path)")
  }

  /// The sleigh's swoop (with its present) as an onion-skin strip (a frame every 0.2 s, the present in red) over a menu bar, with the
  /// island on top, parked in the menu bar and under it (`--snapshots dir --sleigh`). Prints how far the team's box
  /// reaches into the menu bar outside the island (and the empty gap it parks in).
  @MainActor static func sleigh(to dir: URL) {
    let art = Art(scale: 2), s = ShapeSize(width: 185, height: 32, topRadius: 6, bottomRadius: 12), mb: CGFloat = 37, half = s.width / 2
    let pen = Pen(66, 31, scale: 2, origin: CGPoint(x: -2, y: -27)); Scenes.team(art, fly: true, santa: true)(pen)
    let team = pen.image, W: CGFloat = 1000, Hh: CGFloat = 170
    for under in [false, true] {
      let park = SleighPark.spot(s, menuBar: mb, statusLeft: under ? nil : 200).point, right = under ? half : 200
      do {
        let f = Decor.swoop(s: s, park: park, under: under, present: true)
        let ctx = CGContext(data: nil, width: Int(W * 2), height: Int(Hh * 2), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: 2, y: 2)
        let img = { (p: CGPoint) in CGPoint(x: p.x + W / 2, y: Hh - p.y) }
        ctx.setFillColor(rgba(40, 60, 90, 1)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: Hh))
        ctx.setFillColor(rgba(200, 200, 210, 0.35)); ctx.fill(CGRect(x: 0, y: Hh - mb, width: W, height: mb))
        ctx.setFillColor(rgba(255, 0, 0, 0.25))
        ctx.fill(CGRect(x: 0, y: Hh - mb, width: W / 2 - half, height: mb)); ctx.fill(CGRect(x: W / 2 + right, y: Hh - mb, width: W / 2 - right, height: mb))
        var bad: CGFloat = 0
        for i in 0...(f.pos.count - 1) {
          let p = f.pos[i], a = CGFloat(f.rot[i]), k = CGFloat(f.sc[i])
          for c in [CGPoint(x: -2, y: -4), CGPoint(x: 64, y: -4), CGPoint(x: -2, y: 27), CGPoint(x: 64, y: 27)] {   // corners, y up from the tail
            let q = CGPoint(x: p.x + k * (c.x * cos(a) - c.y * sin(a)), y: p.y - k * (c.x * sin(a) + c.y * cos(a)))
            if q.y < mb && (q.x < -half || q.x > right) { bad = max(bad, mb - q.y) }
          }
          guard i % 6 == 0 || i == f.pos.count - 1 else { continue }
          ctx.saveGState(); ctx.setAlpha(0.35 + 0.65 * CGFloat(i) / CGFloat(f.pos.count))
          ctx.translateBy(x: img(p).x, y: img(p).y); ctx.rotate(by: a); ctx.scaleBy(x: k, y: k)
          ctx.draw(team, in: CGRect(x: -2, y: -4, width: 66, height: 31)); ctx.restoreGState()
        }
        if let d = f.drop {
          ctx.setFillColor(rgba(255, 40, 60, 1))
          for t in stride(from: 0.0, through: 1.42, by: 0.06) { let q = img(Decor.presentAt(t, tail: f.pos[d], sc: f.sc[d], s: s)); ctx.fill(CGRect(x: q.x - 2, y: q.y - 2, width: 4, height: 4)) }
        }
        ctx.setFillColor(rgba(0, 0, 0, 1))
        ctx.addPath(CGPath(roundedRect: CGRect(x: W / 2 - half, y: Hh - s.height, width: s.width, height: s.height + 12), cornerWidth: 12, cornerHeight: 12, transform: nil)); ctx.fillPath()
        let name = "sleigh-swoop-\(under ? "under" : "menubar").png"
        try? NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name))
        print(name, "deepest reach into the menu bar beside the island (pt):", Int(bad.rounded(.up)))
      }
    }
  }

  /// Renders every screen in light and dark into `dir` (no window is ever shown on screen). `--loops` writes the tour
  /// page loops as MP4 into `dir/tour-loops`; `--icon` writes the icon set. ONLY=prefix renders a subset.
  @MainActor static func run(to dir: URL) {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    if CommandLine.arguments.contains("--buttons") { ButtonAudit.run(); return }
    if CommandLine.arguments.contains("--idle") { ButtonAudit.idle(); return }
    if CommandLine.arguments.contains("--icon") { icon(to: dir); return }
    if CommandLine.arguments.contains("--memory") { memory(); return }
    if CommandLine.arguments.contains("--loops") { loops(to: dir.appendingPathComponent("tour-loops")); return }
    if CommandLine.arguments.contains("--themes") { themes(to: dir); return }
    if CommandLine.arguments.contains("--sleigh") { sleigh(to: dir); return }
    if CommandLine.arguments.contains("--themefit") { themeFit(to: dir); return }
    if CommandLine.arguments.contains("--appstore") { appStore(to: dir); return }
    if CommandLine.arguments.contains("--web") { web(to: dir); return }
    if CommandLine.arguments.contains("--webloops") { webLoops(to: dir); return }
    let only = ProcessInfo.processInfo.environment["ONLY"]
    let app = AppDelegate()
    app.model = DemoData.model
    Prefs.shared.layout = WidgetLayout([.music, .shelf, .calendar])
    missingSymbols()

    for dark in [false, true] {
      let sfx = dark ? "dark" : "light"
      func shot<V: View>(_ name: String, _ size: CGSize, _ v: V) {
        guard only == nil || name.hasPrefix(only!) else { return }
        render(v, size: size, dark: dark, to: dir.appendingPathComponent("\(name)-\(sfx).png"))
      }
      let m = DemoData.model
      let std = stageLayout([.music, .shelf, .calendar])
      // Island states over a desktop, at 1×.
      shot("island-1-closed", shotSize(std), Shot(layout: std, state: .closed) { EmptyView() })
      shot("island-2-peek", shotSize(std), Shot(layout: std, state: .peek) { EmptyView() })
      // An external display without a notch (30 pt menu bar) in Settings › Displays › Show: the pill at rest.
      let lg = IslandLayout(screen: ScreenInfo(id: 4, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1050),
                                               safeAreaTop: 0, auxLeftWidth: nil, auxRightWidth: nil, isBuiltin: false), config: IslandConfig(restPill: true))
      shot("island-1-closed-external-show", shotSize(std, h: 90), Shot(layout: lg, state: .closed) { EmptyView() })
      for (name, c) in [("music", AppModel.Compact.music), ("timer", .timer), ("calendar", .calendar)] {
        m.timer = CountdownTimer(); if c == .timer { m.timer.start(seconds: 272, now: Date()) }
        m.tick = Date()
        let im = demoIsland(std, compact: c)
        shot("island-3-compact-\(name)", shotSize(std, h: 90), Shot(layout: std, state: .compact, side: im.compactSide) { CompactContent(model: im, app: m) })
        if c == .music {
          // The hover swell of the live activity, and the paused song (bars frozen, before the grace ends).
          shot("island-3-compact-music-swell", shotSize(std, h: 90), Shot(layout: std, state: .compactPeek, side: im.compactSide) {
            CompactContent(model: im, app: m).scaleEffect(IslandLayout.swellContentScale, anchor: .top)
          })
          m.nowPlaying?.playing = false
          shot("island-3-compact-music-paused", shotSize(std, h: 90), Shot(layout: std, state: .compact, side: im.compactSide) { CompactContent(model: im, app: m) })
          m.nowPlaying?.playing = true
        }
      }
      // Two activities at once: music in the pill, a running timer in the bubble.
      m.timer.start(seconds: 272, now: Date()); m.tick = Date()
      let two = demoIsland(std, compact: .music); two.bubble = .timer; two.lastBubble = .timer
      shot("island-3-compact-music-timer-bubble", shotSize(std, h: 90), Shot(layout: std, state: .compact, side: two.compactSide,
                                                                          bubble: AnyView(BubbleContent(model: two, app: m))) { CompactContent(model: two, app: m) })
      m.timer = CountdownTimer()
      let layouts: [(String, [WidgetKind])] = [("standard", [.music, .shelf, .calendar]), ("all4", [.music, .shelf, .calendar, .timer]),
                                               ("clipboard-timer", [.clipboard, .timer]), ("music", [.music]), ("calendar-timer", [.calendar, .timer]),
                                               ("calendar", [.calendar]), ("music-calendar", [.music, .calendar]),
                                               ("five", [.music, .shelf, .calendar, .timer, .calculator]), ("calculator", [.calculator])]
      Prefs.shared.clipboardOn = true
      m.calc = Calculator(); for ch in "12*3+4=" { if let k = Calculator.key(for: ch) { m.calc.press(k) } }
      for (name, w) in layouts {
        let l = stageLayout(w)
        shot("island-4-open-\(name)", shotSize(l), Shot(layout: l, state: .open) { OpenView(model: demoIsland(l), app: m, actions: Actions(), widgets: w, size: .standard) })
      }
      // The user's own timer presets (Settings › Calendar & Timer) beside the calculator mid-sum.
      Prefs.shared.timerPresets = [2, 15, 45, 90]
      m.calc = Calculator(); for ch in "0.1+0.2" { if let k = Calculator.key(for: ch) { m.calc.press(k) } }
      let calcTimer = stageLayout([.calculator, .timer])
      shot("island-4-open-calculator-timer-presets", shotSize(calcTimer), Shot(layout: calcTimer, state: .open) { OpenView(model: demoIsland(calcTimer), app: m, actions: Actions(), widgets: [.calculator, .timer], size: .standard) })
      Prefs.shared.timerPresets = TimerPresets.defaults; m.calc = Calculator()
      // Every widget set (31), dark only: checked for overlaps/truncation (order is covered by the geometry test).
      if !dark {
        let sub = dir.appendingPathComponent("layouts"); try? FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        for mask in 1..<32 {
          let w = WidgetKind.allCases.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element)
          guard w.count <= WidgetLayout.limit, only == nil || "layouts".hasPrefix(only!) || only!.hasPrefix("layouts") else { continue }
          let l = stageLayout(w)
          render(Shot(layout: l, state: .open) { OpenView(model: demoIsland(l), app: m, actions: Actions(), widgets: w, size: .standard) },
                 size: shotSize(l), dark: true, scale: 1, to: sub.appendingPathComponent("open-\(w.map(\.rawValue).joined(separator: "-")).png"))
        }
      }
      m.timer.start(seconds: 300, now: Date().addingTimeInterval(-118))
      let ct = stageLayout([.calendar, .timer])
      shot("island-4-open-timer-running", shotSize(ct), Shot(layout: ct, state: .open) { OpenView(model: demoIsland(ct), app: m, actions: Actions(), widgets: [.calendar, .timer], size: .standard) })
      m.timer = CountdownTimer()
      m.timerMode = .stopwatch; m.stopwatch = Stopwatch(); m.stopwatch.start(now: Date().addingTimeInterval(-754)); m.stopwatch.pause(now: Date())
      shot("island-4-open-stopwatch", shotSize(ct), Shot(layout: ct, state: .open) { OpenView(model: demoIsland(ct), app: m, actions: Actions(), widgets: [.calendar, .timer], size: .standard) })
      m.timerMode = .timer; m.stopwatch = Stopwatch()
      shot("island-5-glass", shotSize(std), Shot(layout: std, state: .open, glass: true) { OpenView(model: demoIsland(std), app: m, actions: Actions(), widgets: [.music, .shelf, .calendar], size: .standard) })
      let solo = stageLayout([.music]), a4 = stageLayout([.music, .shelf, .calendar, .timer])
      shot("island-5-glass-music", shotSize(solo), Shot(layout: solo, state: .open, glass: true) { OpenView(model: demoIsland(solo), app: m, actions: Actions(), widgets: [.music], size: .standard) })
      shot("island-5-glass-all4", shotSize(a4), Shot(layout: a4, state: .open, glass: true) { OpenView(model: demoIsland(a4), app: m, actions: Actions(), widgets: [.music, .shelf, .calendar, .timer], size: .standard) })
      shot("island-5-glass-compact", shotSize(std, h: 90), Shot(layout: std, state: .compact, glass: true) { CompactContent(model: demoIsland(std, compact: .music), app: m) })
      // Paused player (play shown in the circle) and a browser tab as the source (App Store build: no controls).
      m.nowPlaying?.playing = false
      shot("island-4-open-music-paused", shotSize(solo), Shot(layout: solo, state: .open) { OpenView(model: demoIsland(solo), app: m, actions: Actions(), widgets: [.music], size: .standard) })
      m.nowPlaying?.playing = true
      // Song recognition: listening, then the song found (opens it in Apple Music).
      Prefs.shared.songRecognition = true
      for (name, r) in [("listening", SongRecognition.listening), ("found", .found(title: "Golden Hour", artist: "Mira Vale", link: URL(string: "https://music.apple.com")))] {
        m.recognition = r
        shot("island-4-open-music-recognition-\(name)", shotSize(solo), Shot(layout: solo, state: .open) { OpenView(model: demoIsland(solo), app: m, actions: Actions(), widgets: [.music], size: .standard) })
      }
      m.recognition = .idle; Prefs.shared.songRecognition = false
      // Dragging the progress line (bigger line, thumb, time bubble).
      m.seekHover = true; m.scrub = 0.42
      shot("island-4-open-music-seek", shotSize(solo), Shot(layout: solo, state: .open) { OpenView(model: demoIsland(solo), app: m, actions: Actions(), widgets: [.music], size: .standard) })
      m.seekHover = false; m.scrub = nil
      let saved = (m.nowPlaying, m.player, m.sourceName, m.sourceBundleID, m.artwork, m.artworkTint, m.duration)
      m.nowPlaying = NowPlaying(title: "Open Road Lights", artist: "June Arden", playing: false, source: "YouTube Music · Chrome")
      m.player = .other; m.sourceName = "YouTube Music · Chrome"; m.sourceBundleID = "com.google.Chrome"; m.artwork = nil; m.artworkTint = nil; m.duration = nil
      shot("island-4-open-music-browser", shotSize(std), Shot(layout: std, state: .open) { OpenView(model: demoIsland(std), app: m, actions: Actions(), widgets: [.music, .shelf, .calendar], size: .standard) })
      (m.nowPlaying, m.player, m.sourceName, m.sourceBundleID, m.artwork, m.artworkTint, m.duration) = saved
      let empty = AppModel(); empty.power = m.power; empty.calendarAccess = .notAsked
      Prefs.shared.clipboardOn = false
      let off = stageLayout([.music, .shelf, .calendar, .clipboard])
      shot("island-6-open-empty-states", shotSize(off), Shot(layout: off, state: .open) { OpenView(model: demoIsland(off), app: empty, actions: Actions(), widgets: [.music, .shelf, .calendar, .clipboard], size: .standard) })
      Prefs.shared.clipboardOn = true
      shot("island-7-drop-targets", shotSize(std), Shot(layout: std, state: .open) {
        VStack(spacing: 8) {
          TopRow(layout: std, app: m, actions: Actions()).frame(height: std.core.height)
          DropTargets(target: .airdrop).frame(height: IslandSize.rowHeight).padding(.horizontal, IslandSize.pad + IslandSize.ear)
        }.foregroundStyle(.white)
      })

      // Agents, downloads, notes, mirror.
      Prefs.shared.mirrorOn = true
      m.capture = CaptureState(mic: true, app: "FaceTime")
      for (name, app, c) in [("agent-approval", m, AppModel.Compact.agent), ("agent-working", DemoData.agentsApproved, .agent), ("download", m, .download),
                             ("capture", m, .capture), ("stopwatch", m, .stopwatch), ("hotspot", m, .hotspot)] {
        if c == .stopwatch { m.stopwatch = Stopwatch(); m.stopwatch.start(now: Date().addingTimeInterval(-754)); m.tick = Date() }
        let im = demoIsland(std, compact: c, app: app)
        shot("island-3-compact-\(name)", shotSize(std, h: 90), Shot(layout: std, state: .compact, side: im.compactSide) { CompactContent(model: im, app: app) })
      }
      for (name, w) in [("agents", [WidgetKind.agents]), ("agents-music", [.agents, .music]), ("downloads-notes-mirror", [.downloads, .notes, .mirror]),
                        ("notes", [.notes]), ("all-extras", [.agents, .downloads, .notes, .mirror])] {
        let l = stageLayout(w)
        shot("island-8-open-\(name)", shotSize(l), Shot(layout: l, state: .open) { OpenView(model: demoIsland(l), app: m, actions: Actions(), widgets: w, size: .standard) })
      }
      let notes1 = stageLayout([.notes]), notes2 = stageLayout([.music, .notes])
      m.notesList = true
      shot("island-8-open-notes-list", shotSize(notes1), Shot(layout: notes1, state: .open) { OpenView(model: demoIsland(notes1), app: m, actions: Actions(), widgets: [.notes], size: .standard) })
      shot("island-8-open-music-notes-list", shotSize(notes2), Shot(layout: notes2, state: .open) { OpenView(model: demoIsland(notes2), app: m, actions: Actions(), widgets: [.music, .notes], size: .standard) })
      m.notesList = false
      shot("island-8-open-music-notes", shotSize(notes2), Shot(layout: notes2, state: .open) { OpenView(model: demoIsland(notes2), app: m, actions: Actions(), widgets: [.music, .notes], size: .standard) })
      let none = AppModel(); none.power = m.power
      Prefs.shared.mirrorOn = false
      let off4 = stageLayout([.agents, .downloads, .notes, .mirror])
      shot("island-8-open-extras-offers", shotSize(off4), Shot(layout: off4, state: .open) { OpenView(model: demoIsland(off4), app: none, actions: Actions(), widgets: [.agents, .downloads, .notes, .mirror], size: .standard) })
      for a in AgentKind.allCases {
        shot("settings-connect-\(a.rawValue)", CGSize(width: 660, height: 560), ConnectSheet(agent: a, app: a == DemoData.agent ? m : none) {}.background(Color(nsColor: .windowBackgroundColor)))
      }

      // Every wing, beside and below.
      let wings: [(String, Wing)] = [
        ("volume", VolumeReading.wing(from: .init(scalar: 0.4, muted: false), to: .init(scalar: 0.56, muted: false))!),
        ("muted", VolumeReading.wing(from: .init(scalar: 0.4, muted: false), to: .init(scalar: 0.4, muted: true))!),
        ("charging", PowerSnapshot.wing(from: .init(onAC: false, charging: false, charged: false, percent: 64), to: .init(onAC: true, charging: true, charged: false, percent: 64))!),
        ("unplugged", PowerSnapshot.wing(from: .init(onAC: true, charging: true, charged: false, percent: 64), to: .init(onAC: false, charging: false, charged: false, percent: 64))!),
        ("charged", PowerSnapshot.wing(from: .init(onAC: true, charging: true, charged: false, percent: 99), to: .init(onAC: true, charging: false, charged: true, percent: 100))!),
        ("low", PowerSnapshot.wing(from: .init(onAC: false, charging: false, charged: false, percent: 21), to: .init(onAC: false, charging: false, charged: false, percent: 20))!),
        ("very-low", PowerSnapshot.wing(from: .init(onAC: false, charging: false, charged: false, percent: 11), to: .init(onAC: false, charging: false, charged: false, percent: 10))!),
        ("airpods", bluetoothWing(name: "AirPods Pro", kind: .headphones, connected: true, vendorID: AppleAudio.vendor, productID: 0x2024)),
        ("keyboard-off", bluetoothWing(name: "MX Keys", kind: .keyboard, connected: false)),
        ("focus", focusWing(on: true)),
        ("song", NowPlaying.wing(from: nil, to: NowPlaying(title: "Sunset Lines", artist: "Pale Harbor", playing: true, source: "Music"))!),
        ("shelf", Wing(symbol: "tray.and.arrow.down.fill", label: "Shelf", value: "3 files", tint: .green)),
        ("converted", Wing(symbol: "checkmark.circle.fill", label: "JPG · 2", value: "Saved", tint: .green)),
        ("copied", Wing(symbol: "doc.on.doc.fill", label: "Copied", value: "⌘V")),
        ("timer-done", Wing(symbol: "timer", label: "Timer", value: "Done", tint: .green)),
        ("agent-approval", Wing(symbol: DemoData.agent.symbol, label: "website", value: "Approve?", tint: .orange)),
        ("agent-done", Wing(symbol: AgentKind.codex.symbol, label: "api", value: "Done", tint: .green)),
        ("downloaded", Wing(symbol: "arrow.down.circle.fill", label: "Downloaded", value: "setup.dmg", tint: .green)),
        // Accessories: drawn at the end of the ring's stroke animation (a still has no time).
        ("mouse-connected", { var w = AccessoryBattery.wing(name: "Magic Mouse", kind: .magicMouse, percent: 82, connected: true); w.ringFrom = w.level; return w }()),
        ("keyboard-low", AccessoryBattery.lowWing(name: "Magic Keyboard", kind: .keyboard, percent: 8)),
        ("trackpad-off", { var w = AccessoryBattery.wing(name: "Magic Trackpad", kind: .trackpad, percent: 64, connected: false); w.ringFrom = 0; return w }()),
        ("controller", { var w = AccessoryBattery.wing(name: "Controller", kind: .controller, percent: 45, connected: true); w.ringFrom = w.level; return w }()),
        ("capture", CaptureState.wing(from: .idle, to: CaptureState(mic: true, app: "FaceTime"))!),
        ("unlock", unlockWing),
      ]
      for (i, (name, w)) in wings.enumerated() {
        let l = stageLayout([.music])
        shot("wing-\(String(format: "%02d", i + 1))-\(name)", shotSize(l, h: 90), Shot(layout: l, state: .wing, side: WingView.side(for: w)) { WingView(wing: w, coreWidth: l.core.width, height: l.core.height) })
      }
      // AirPods / Beats: every model symbol ("Connected", no battery), then the website build's battery variants.
      var audio: [(String, Wing)] = Set(AppleAudio.symbols.values).sorted().map { sym in
        ("connected-\(sym)", bluetoothWing(name: "Headphones", kind: .headphones, connected: true,
                                           vendorID: AppleAudio.vendor, productID: AppleAudio.symbols.first { $0.value == sym }!.key))
      }
      audio += [
        ("battery-buds-case", AudioBattery(left: 80, right: 75, caseLevel: 66, single: 0).wing(name: "AirPods Pro", symbol: "airpods.pro")!),
        ("battery-buds-even", AudioBattery(left: 90, right: 90, caseLevel: 0, single: 0).wing(name: "AirPods 4", symbol: "airpods.gen4")!),
        ("battery-one-bud-low", AudioBattery(left: 0, right: 15, caseLevel: 40, single: 0).wing(name: "AirPods", symbol: "airpods")!),
        ("battery-max-very-low", AudioBattery(left: 0, right: 0, caseLevel: 0, single: 8).wing(name: "AirPods Max", symbol: "airpods.max")!),
      ].map { n, w in var w = w; w.ringFrom = w.level; return (n, w) }   // a still shows the end of the ring's fill
      for (name, w) in audio {
        let l = stageLayout([.music])
        shot("wing-airpods-\(name)", shotSize(l, h: 90), Shot(layout: l, state: .wing, side: WingView.side(for: w)) { WingView(wing: w, coreWidth: l.core.width, height: l.core.height) })
      }
      for (name, w) in wings.prefix(3) {
        let l = stageLayout([.music], wingStyle: .below)
        shot("wing-below-\(name)", shotSize(l, h: 110), Shot(layout: l, state: .wing) { WingView(wing: w, coreWidth: l.core.width, height: l.core.height, style: .below) })
      }

      // Pocket, clipboard shelf, lock row.
      let pe = PocketModel(); pe.targeted = true
      shot("pocket-1-empty", CGSize(width: 420, height: 300), Desk { PocketView(model: pe) })
      let pf = PocketModel(); pf.files = ["Hero shot.heic", "Logo.png", "Brief.pdf"].map { URL(fileURLWithPath: "/Demo/\($0)") }
      pf.status = "Saved 2 as JPG next to the originals"
      shot("pocket-2-files", CGSize(width: 420, height: 300), Desk { PocketView(model: pf) })
      m.clipQuery = ""; m.clipKind = nil
      shot("clipboard-1-shelf", CGSize(width: 1300, height: 420), Desk(bottom: true) { ClipboardShelfView(app: m).frame(width: 1240, height: ClipboardShelf.height) })
      m.clipKind = .link
      shot("clipboard-2-links", CGSize(width: 1300, height: 420), Desk(bottom: true) { ClipboardShelfView(app: m).frame(width: 1240, height: ClipboardShelf.height) })
      m.clipKind = nil
      shot("lock-row", CGSize(width: 520, height: 120), Desk { LockRow(app: m).frame(width: 440, height: 44) })

      // Tour pages, each at a telling moment of its loop.
      for p in TourPage.allCases {
        let tour = TourModel(); tour.page = p
        shot("tour-\(String(format: "%02d", p.rawValue + 1))-\(p)", TourView.size,
             TourView(app: app, tour: tour).environment(\.demoTime, tourStill[p]!))
      }

      // Every Settings page.
      for page in SettingsPage.allCases {
        SettingsState.shared.page = page
        shot("settings-\(String(format: "%02d", SettingsPage.allCases.firstIndex(of: page)! + 1))-\(page.rawValue)", SettingsView.size, SettingsView(app: app))
      }
    }
    print("snapshots written to \(dir.path)")
  }

  static let tourStill: [TourPage: Double] = [.welcome: 2.6, .open: 2.2, .wings: 5.8, .live: 3.6, .music: 4.2, .shelf: 6.9, .clipboard: 4.3,
                                              .notes: 3.0, .agents: 6.6, .look: 3.3, .permissions: 2.0, .done: 1.6]
  static let loopLength: [TourPage: Double] = [.welcome: 6.4, .open: 9, .wings: 9.2, .live: 10, .music: 9.4, .shelf: 10, .clipboard: 7.6,
                                               .notes: 8, .agents: 11.6, .look: 11.4, .permissions: 6, .done: 6]

  static func shotSize(_ l: IslandLayout, h: CGFloat? = nil) -> CGSize {
    CGSize(width: max(l.shape(.open).width + 420, 900), height: h ?? l.shape(.open).height + 60)
  }

  /// An island in a state over a slice of desktop (wallpaper + menu bar), 1×.
  struct Shot<C: View>: View {
    let layout: IslandLayout
    let state: IslandState
    var glass = false
    var side: CGFloat? = nil
    var bubble: AnyView? = nil
    var bare = false   // App Store renders: the island alone on a transparent background
    @ViewBuilder var content: C
    static func size(_ l: IslandLayout, h: CGFloat? = nil) -> CGSize {
      CGSize(width: max(l.shape(.open).width + 420, 900), height: h ?? l.shape(.open).height + 60)
    }
    var body: some View {
      ZStack(alignment: .top) {
        if !bare { Wallpaper() }
        if !bare { HStack {
          HStack(spacing: 14) { Image(systemName: "apple.logo"); Text("Finder").bold(); Text("File"); Text("Edit"); Text("View") }
          Spacer()
          HStack(spacing: 12) { Image(systemName: "wifi"); Image(systemName: "battery.75percent"); Text("10:05") }
        }
        .font(.system(size: 13)).foregroundStyle(.white).padding(.horizontal, 16).frame(height: layout.core.height) }
        IslandPreview(state: state, layout: layout, scale: 1, glass: glass, showWallpaper: false, side: side, bubble: bubble) { content }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      .environment(\.demoClock, 1.3)
      .environment(\.islandOpen, false)
    }
  }

  /// A plain desktop behind floating chrome.
  struct Desk<C: View>: View {
    var bottom = false
    @ViewBuilder var content: C
    var body: some View {
      ZStack(alignment: bottom ? .bottom : .center) { Wallpaper(); content.padding(.bottom, bottom ? 24 : 0) }
        .environment(\.demoClock, 1.3)
    }
  }

  /// Each tour page's loop as an MP4 (two passes, 30 fps), light and dark: frames rendered offscreen, never on screen.
  @MainActor static func loops(to dir: URL) {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let only = ProcessInfo.processInfo.environment["ONLY"]
    let dark = ProcessInfo.processInfo.environment["LIGHT"] == nil
    for p in TourPage.allCases where only == nil || "\(p)".hasPrefix(only!) {
      let len = loopLength[p]!, fps = 30.0, n = Int(len * fps)
      let url = dir.appendingPathComponent("tour-\(String(format: "%02d", p.rawValue + 1))-\(p)\(dark ? "" : "-light").mp4")
      let tour = TourModel(); tour.page = p
      let started = Date()
      writeMP4(url: url, width: 1170, height: 990, count: n, fps: Int32(fps)) { i in
        let r = ImageRenderer(content: TourView(app: nil, tour: tour)
          .environment(\.demoTime, Double(i) / fps).environment(\.colorScheme, dark ? .dark : .light)
          .frame(width: TourView.size.width, height: TourView.size.height))
        r.scale = 1.5
        return r.cgImage
      }
      print(String(format: "%@ %d frames in %.1f s", url.lastPathComponent, n, Date().timeIntervalSince(started)))
    }
  }

  @MainActor static func writeMP4(url: URL, width: Int, height: Int, count: Int, fps: Int32, bitrate: Int = 5_000_000, frame: (Int) -> CGImage?) {
    try? FileManager.default.removeItem(at: url)
    guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return }
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
      AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
      AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: bitrate]])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width,
      kCVPixelBufferHeightKey as String: height])
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)
    for i in 0..<count {
      guard let img = frame(i), let pool = adaptor.pixelBufferPool else { continue }
      var pb: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
      guard let pb else { continue }
      CVPixelBufferLockBaseAddress(pb, [])
      let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: width, height: height, bitsPerComponent: 8,
                          bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
      ctx?.setFillColor(.black); ctx?.fill(CGRect(x: 0, y: 0, width: width, height: height))
      ctx?.draw(img, in: CGRect(x: 0, y: 0, width: width, height: height))
      CVPixelBufferUnlockBaseAddress(pb, [])
      while !input.isReadyForMoreMediaData { usleep(2000) }
      adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: fps))
    }
    input.markAsFinished()
    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    done.wait()
  }

  /// Real AppKit-backed rendering (Form rows, switches, pickers need a real view tree), in a window far off every display.
  @MainActor static func render<V: View>(_ view: V, size: CGSize, dark: Bool, scale: CGFloat = 2, to url: URL) {
    try? bitmap(view, size: size, dark: dark, scale: scale).representation(using: .png, properties: [:])?.write(to: url)
  }

  @MainActor static func bitmap<V: View>(_ view: V, size: CGSize, dark: Bool, scale: CGFloat) -> NSBitmapImageRep {
    let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
    let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, dark ? .dark : .light))
    host.frame = CGRect(origin: .zero, size: size)
    host.appearance = appearance
    let w = NSWindow(contentRect: CGRect(x: -30_000, y: -30_000, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
    w.appearance = appearance
    w.contentView = host
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.25))
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    appearance.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: rep) }
    w.contentView = nil
    return rep
  }

  /// The menu-bar glyph at 4× (the app icon itself is rendered from Resources/AppIcon*.svg by scripts/make-icon.sh).
  @MainActor static func icon(to dir: URL) {
    let glyph = AppDelegate.menuGlyph()
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 72, pixelsHigh: 72, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: 18, height: 18)
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    glyph.draw(in: NSRect(x: 0, y: 0, width: 18, height: 18)); NSGraphicsContext.restoreGraphicsState()
    try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("menubar-glyph@4x.png"))
    print("menu-bar glyph written to \(dir.path)")
  }

  /// Footprint after hosting each big surface in an offscreen window (to find memory spikes without opening windows).
  @MainActor static func memory() {
    func mb() -> Double {
      var info = task_vm_info_data_t(); var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
      _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
      return Double(info.phys_footprint) / 1_048_576
    }
    let app = AppDelegate(); app.model = DemoData.model
    print(String(format: "baseline %.0f MB", mb()))
    func host<V: View>(_ name: String, _ size: CGSize, _ v: V) {
      let h = NSHostingView(rootView: v.frame(width: size.width, height: size.height))
      let w = NSWindow(contentRect: CGRect(x: -30_000, y: -30_000, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
      w.contentView = h; h.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.3))
      let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds)!; h.cacheDisplay(in: h.bounds, to: rep)
      print(String(format: "%@ %.0f MB", name, mb()))
      w.contentView = nil
    }
    for k in WidgetKind.allCases { host("widget \(k.rawValue)", CGSize(width: 300, height: 140), WidgetCard(kind: k, app: DemoData.model, actions: Actions())) }
    let l = stageLayout([.music, .shelf, .calendar, .timer])
    host("open island", l.panelFrame.size, OpenView(model: demoIsland(l), app: DemoData.model, actions: Actions(), widgets: [.music, .shelf, .calendar, .timer], size: .standard))
    for p in SettingsPage.allCases { SettingsState.shared.page = p; host("settings \(p.rawValue)", SettingsView.size, SettingsView(app: app)) }
    let t = TourModel(); host("tour", TourView.size, TourView(app: app, tour: t))
    host("clipboard shelf", CGSize(width: 1400, height: 330), ClipboardShelfView(app: DemoData.model))
    RunLoop.main.run(until: Date().addingTimeInterval(2))
    print(String(format: "end %.0f MB", mb())); fflush(stdout)
    if ProcessInfo.processInfo.environment["HOLD"] != nil { RunLoop.main.run(until: Date().addingTimeInterval(25)) }
  }

  /// Every SF Symbol name we use must exist on this macOS, or a blank shows.
  @MainActor static func missingSymbols() {
    let names = WidgetKind.allCases.map(\.symbol) + WingKind.allCases.map(\.symbol) + SettingsPage.allCases.map(\.symbol)
      + ClipItem.Kind.allCases.map(\.symbol) + Array(AppleAudio.symbols.values) + ["airpods", "battery.100percent.bolt", "battery.25percent", "battery.0percent", "battery.75percent", "powerplug",
         "powerplug.fill", "speaker.slash.fill", "speaker.wave.1.fill", "speaker.wave.3.fill", "moon.fill", "moon", "play.fill", "pause.fill",
         "backward.fill", "forward.fill", "tray.and.arrow.down.fill", "dot.radiowaves.left.and.right", "arrow.down.doc", "ellipsis.circle.fill",
         "checkmark.circle.fill", "doc.on.doc.fill", "hand.raised.fingers.spread.fill", "arrow.down.to.line", "arrow.triangle.2.circlepath",
         "cursorarrow", "lock.shield.fill", "cloud.fill", "line.diagonal", "hand.point.up.left.fill", "keyboard", "computermouse",
         "gamecontroller", "headphones", "timer", "checkmark", "plus", "xmark", "gearshape.fill", "lock.fill", "exclamationmark.triangle.fill",
         "hand.raised.slash", "line.3.horizontal", "xmark.circle.fill", "arrow.left.and.right", "arrow.down", "arrow.up", "arrow.left", "arrow.right", "safari", "minus.circle",
         "star.fill", "info.circle", "magnifyingglass", "wifi", "apple.logo", "arrow.down.circle.fill", "arrow.up.circle.fill",
         "arrow.left.circle.fill", "arrow.right.circle.fill", "sparkles", "doc.on.clipboard", "photo", "doc"]
    let missing = Set(names).filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil }
    print(missing.isEmpty ? "all SF Symbols found" : "MISSING SF Symbols: \(missing.sorted())")
  }
}
#endif
