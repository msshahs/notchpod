import AppKit
import NotchpodCore
import SwiftUI

#if DEBUG
extension Snapshot {
  /// Neutral fixtures for public art (App Store, website): no third-party app names or icons.
  @MainActor static func neutralFixtures(_ m: AppModel) {
    m.sourceBundleID = nil   // no player icon badge on the artwork
    var h = ClipHistory()
    let clips: [(ClipItem.Kind, String, String, Double)] = [
      (.link, "https://example.com/brand/colour-guide", "Browser", 40),
      (.text, "Meet at the café on 5th at 6 — I'll bring the prints.", "Chat", 300),
      (.color, "#B7F34A", "Design", 900),
      (.file, "/Users/you/Desktop/Hero shot.heic\n/Users/you/Desktop/Logo.png", "Files", 3_000),
      (.text, "let island = IslandLayout(screen: main)", "Editor", 7_200),
      (.link, "https://example.com/gift-list", "Browser", 20_000),
    ]
    for (kind, t, a, age) in clips.reversed() { h.add(ClipItem(kind: kind, text: t, date: Date().addingTimeInterval(-age), sourceApp: a), limit: 50, retention: .forever, now: Date()) }
    h.togglePin(h.items[2].id)
    m.clips = h
    m.downloads = [DownloadItem(file: "Holiday photos.zip.download", name: "Holiday photos.zip", bytes: 1_210_000_000, total: 1_900_000_000, rate: 38_000_000)]
    var b = AgentBoard(); let t = DemoData.now   // one session asking to run a command; no terminal app names
    b.apply(AgentEvent(agent: .claude, kind: .working, session: "a2", project: "storefront-checkout-redesign", detail: "Thinking"), now: t.addingTimeInterval(-95))
    b.apply(AgentEvent(agent: .claude, kind: .approval, session: "a2", tool: "Bash", detail: "make release", request: String(repeating: "a", count: 32)), now: t.addingTimeInterval(-4))
    m.agents = b; m.agentLive = b.compact { _ in true }; m.agentLiveCount = b.activeCount { _ in true }
    // The calendar card labels events against the real clock: one-minute events keep "Now · until …" out of the art
    // whenever it is rendered (the card shows start times only).
    m.events = m.events.map { AgendaEvent(id: $0.id, title: $0.title, start: $0.start, end: $0.allDay ? $0.end : $0.start.addingTimeInterval(60),
                                          allDay: $0.allDay, colorHex: $0.colorHex) }
    m.capture = CaptureState(mic: true, app: "Video call")
    Prefs.shared.clipboardOn = true; Prefs.shared.mirrorOn = false
  }

  /// App Store art (`--snapshots dir --appstore`): the island's real states at 3× on a transparent background, to be
  /// laid on the store backdrops by scripts/release-screenshots.sh. Neutral fixtures: no third-party app names or icons.
  @MainActor static func appStore(to dir: URL) {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let k: CGFloat = 3, m = DemoData.model
    neutralFixtures(m)

    func save(_ rep: NSBitmapImageRep, _ name: String) { try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(name).png")) }
    func island<V: View>(_ l: IslandLayout, _ state: IslandState, side: CGFloat? = nil, bubble: AnyView? = nil, pad: CGSize = CGSize(width: 60, height: 40),
                         @ViewBuilder _ v: () -> V) -> (some View, CGSize) {
      let s = l.shape(state, side: side)
      return (Shot(layout: l, state: state, side: side, bubble: bubble, bare: true) { v() }, CGSize(width: s.width + pad.width * 2, height: s.height + pad.height))
    }
    func shot<V: View>(_ name: String, _ x: (V, CGSize), scale: CGFloat = k) { save(bitmap(x.0, size: x.1, dark: true, scale: scale), name) }
    func open(_ w: [WidgetKind]) -> (some View, CGSize) {
      let l = stageLayout(w)
      return island(l, .open) { OpenView(model: demoIsland(l), app: m, actions: Actions(), widgets: w, size: .standard) }
    }

    // Open islands.
    for (name, w) in [("open-all4", [WidgetKind.music, .shelf, .calendar, .timer]), ("open-music", [.music]), ("open-music-calendar", [.music, .calendar]),
                      ("open-agents", [.agents]), ("open-agents-music", [.agents, .music]), ("open-clipboard-timer", [.clipboard, .timer]),
                      ("open-notes", [.notes]), ("open-notes-calendar", [.notes, .calendar]), ("open-calendar-timer", [.calendar, .timer]),
                      ("open-downloads-notes", [.downloads, .notes]), ("open-shelf", [.shelf]), ("open-shelf-music", [.shelf, .music]), ("open-shelf-downloads", [.shelf, .downloads]),
                      ("open-agents-calendar", [.agents, .calendar]), ("open-music-shelf-calendar", [.music, .shelf, .calendar])] {
      shot(name, open(w))
    }
    m.timer.start(seconds: 1500, now: Date().addingTimeInterval(-382)); m.tick = Date()
    shot("open-notes-calendar-timer", open([.notes, .calendar, .timer]))
    shot("open-calendar-timer-running", open([.calendar, .timer]))
    m.timer = CountdownTimer()
    Prefs.shared.songRecognition = true
    m.recognition = .found(title: "Golden Hour", artist: "Mira Vale", link: nil)
    shot("open-music-found", open([.music]))
    m.recognition = .idle; Prefs.shared.songRecognition = false
    m.seekHover = true; m.scrub = 0.42
    shot("open-music-seek", open([.music]))
    m.seekHover = false; m.scrub = nil
    // The music frame: recognition as the music card alone (listening, then the song found).
    shot("hero-open-music", open([.music]), scale: 4)   // the music frame's hero
    if let art = m.artwork, let tiff = art.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) { save(rep, "artwork") }   // blurred backdrops
    let solo = stageLayout([.music])
    let cf = IslandSize.standard.cardFrames(for: WidgetLayout([.music]), notchHeight: solo.core.height, islandWidth: solo.shape(.open).width)[0]
    Prefs.shared.songRecognition = true
    for (name, r) in [("listening", SongRecognition.listening), ("found", .found(title: "Golden Hour", artist: "Mira Vale", link: nil))] {
      m.recognition = r
      let card = WidgetCard(kind: .music, app: m, actions: Actions(), solo: true).frame(width: cf.width, height: cf.height).foregroundStyle(.white)
        .padding(14).background(RoundedRectangle(cornerRadius: 34, style: .continuous).fill(.black)).padding(30).environment(\.demoClock, 1.3)
      save(bitmap(card, size: CGSize(width: cf.width + 88, height: cf.height + 88), dark: true, scale: k), "card-music-\(name)")
    }
    m.recognition = .idle; Prefs.shared.songRecognition = false
    let std = stageLayout([.music, .shelf, .calendar])
    shot("open-shelf-drop", island(std, .open) {
      VStack(spacing: 8) {
        TopRow(layout: std, app: m, actions: Actions()).frame(height: std.core.height)
        DropTargets(target: .airdrop).frame(height: IslandSize.rowHeight).padding(.horizontal, IslandSize.pad + IslandSize.ear)
      }.foregroundStyle(.white)
    })

    // Live activities beside the notch.
    for (name, c) in [("music", AppModel.Compact.music), ("agent", .agent), ("calendar", .calendar), ("download", .download)] {
      let im = demoIsland(std, compact: c)
      shot("compact-\(name)", island(std, .compact, side: im.compactSide, pad: CGSize(width: 40, height: 16)) { CompactContent(model: im, app: m) })
    }
    let hm = demoIsland(std, compact: .music)   // the music frame's hero, at 6×
    shot("hero-compact-music", island(std, .compact, side: hm.compactSide, pad: CGSize(width: 40, height: 16)) { CompactContent(model: hm, app: m) }, scale: 6)
    m.timer.start(seconds: 272, now: Date()); m.tick = Date()
    for (name, c) in [("timer", AppModel.Compact.timer)] {
      let im = demoIsland(std, compact: c)
      shot("compact-\(name)", island(std, .compact, side: im.compactSide, pad: CGSize(width: 40, height: 16)) { CompactContent(model: im, app: m) })
    }
    let two = demoIsland(std, compact: .music); two.bubble = .timer; two.lastBubble = .timer
    shot("compact-music-timer", island(std, .compact, side: two.compactSide, bubble: AnyView(BubbleContent(model: two, app: m)), pad: CGSize(width: 80, height: 16)) {
      CompactContent(model: two, app: m)
    })
    m.timer = CountdownTimer()
    // A display without a notch: the pill.
    let pill = IslandLayout(screen: ScreenInfo(id: 4, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1050),
                                               safeAreaTop: 0, auxLeftWidth: nil, auxRightWidth: nil, isBuiltin: false), config: IslandConfig(restPill: true))
    let pm = demoIsland(pill, compact: .music)
    shot("pill-compact-music", island(pill, .compact, side: pm.compactSide, pad: CGSize(width: 40, height: 16)) { CompactContent(model: pm, app: m) })

    // Pop-ups (neutral device names).
    let wings: [(String, Wing)] = [
      ("volume", VolumeReading.wing(from: .init(scalar: 0.4, muted: false), to: .init(scalar: 0.56, muted: false))!),
      ("charging", PowerSnapshot.wing(from: .init(onAC: false, charging: false, charged: false, percent: 64), to: .init(onAC: true, charging: true, charged: false, percent: 64))!),
      ("headphones", bluetoothWing(name: "Headphones", kind: .headphones, connected: true, vendorID: AppleAudio.vendor, productID: 0x2024)),
      ("focus", focusWing(on: true)),
      ("song", NowPlaying.wing(from: nil, to: NowPlaying(title: "Sunset Lines", artist: "Pale Harbor", playing: true, source: "Music"))!),
      ("next", Wing(symbol: "forward.fill", label: "Next", value: AppModel.Player.music.rawValue, seconds: 1, kind: .music)),   // as skip(_:) shows it
      ("timer-done", Wing(symbol: "timer", label: "Timer", value: "Done", tint: .green)),
      ("agent-approval", Wing(symbol: DemoData.agent.symbol, label: "checkout", value: "Approve?", tint: .orange)),
      ("agent-done", Wing(symbol: AgentKind.codex.symbol, label: "payments", value: "Done", tint: .green)),
      ("mouse", { var w = AccessoryBattery.wing(name: "Mouse", kind: .magicMouse, percent: 82, connected: true); w.ringFrom = w.level; return w }()),
      ("keyboard-low", AccessoryBattery.lowWing(name: "Keyboard", kind: .keyboard, percent: 8)),
      ("unlock", unlockWing),
      ("shelf", Wing(symbol: "tray.and.arrow.down.fill", label: "Shelf", value: "3 files", tint: .green)),
      ("copied", Wing(symbol: "doc.on.doc.fill", label: "Copied", value: "⌘V")),
      ("downloaded", Wing(symbol: "arrow.down.circle.fill", label: "Downloaded", value: "Photos.zip", tint: .green)),
      ("capture", CaptureState.wing(from: .idle, to: CaptureState(mic: true, app: "Video call"))!),
    ]
    let ml = stageLayout([.music])
    for (name, w) in wings {
      shot("wing-\(name)", island(ml, .wing, side: WingView.side(for: w), pad: CGSize(width: 40, height: 16)) { WingView(wing: w, coreWidth: ml.core.width, height: ml.core.height) })
    }

    // Clipboard shelf and Pocket, on transparent.
    m.clipQuery = ""; m.clipKind = nil
    save(bitmap(ClipboardShelfView(app: m).frame(width: 1240, height: ClipboardShelf.height).padding(30), size: CGSize(width: 1300, height: ClipboardShelf.height + 60), dark: true, scale: k), "clipboard-shelf")
    let pf = PocketModel(); pf.files = ["Hero shot.heic", "Logo.png", "Brief.pdf"].map { URL(fileURLWithPath: "/Demo/\($0)") }
    pf.status = "Saved 2 as JPG next to the originals"
    save(bitmap(PocketView(model: pf).padding(30), size: CGSize(width: 420, height: 300), dark: true, scale: k), "pocket-files")

    // Themes: the decorations around the real island (back pieces, the island with its widgets, front pieces).
    func themed(_ theme: ThemeChoice, _ name: String, _ l: IslandLayout, _ state: IslandState, side: CGFloat? = nil, margin: CGSize = CGSize(width: 260, height: 90),
                scale k: CGFloat = k, @ViewBuilder _ v: () -> some View) {
      let art = Art(scale: k)
      Prefs.shared.theme = theme
      m.themeAccent = Scenes.accent(theme).map { NSColor(srgbRed: $0.0 / 255, green: $0.1 / 255, blue: $0.2 / 255, alpha: 1) }
      let s = l.shape(state, side: side), size = CGSize(width: s.width + margin.width * 2, height: s.height + margin.height)
      let inner = bitmap(Shot(layout: l, state: state, side: side, bare: true) { v() }, size: size, dark: true, scale: k).cgImage!
      let img = Decor.thumbnail(theme, art: art, shape: s, size: size, scale: k, sky: false, island: inner)
      save(NSBitmapImageRep(cgImage: img), name)
    }
    let looks: [ThemeChoice] = [.everyday(.classic), .everyday(.glow), .everyday(.clean), .everyday(.playful)] + ChristmasLook.allCases.map(ThemeChoice.christmas)
    let a4 = stageLayout([.music, .shelf, .calendar, .timer]), mc = stageLayout([.music, .calendar])
    for look in looks {
      let im = demoIsland(std, compact: .music)
      themed(look, "theme-\(look.raw)-compact", std, .compact, side: im.compactSide, margin: CGSize(width: 150, height: 60)) { CompactContent(model: im, app: m) }
      themed(look, "theme-\(look.raw)-open", mc, .open) { OpenView(model: demoIsland(mc), app: m, actions: Actions(), widgets: [.music, .calendar], size: .standard) }
    }
    let hero = demoIsland(std, compact: .music)   // the close-up on the second screenshot, at 5×
    themed(.christmas(.complete), "hero-christmas.A-compact", std, .compact, side: hero.compactSide, margin: CGSize(width: 150, height: 60), scale: 5) {
      CompactContent(model: hero, app: m)
    }
    themed(.christmas(.complete), "theme-christmas.A-open-all4", a4, .open) {
      OpenView(model: demoIsland(a4), app: m, actions: Actions(), widgets: [.music, .shelf, .calendar, .timer], size: .standard)
    }
    Prefs.shared.theme = .default; m.themeAccent = nil
    print("App Store art written to \(dir.path)")
  }
}
#endif
