import AppKit
import NotchpodCore
import SwiftUI

#if DEBUG
// The website's feature loops: each a pure function of time built from the app's real views (OpenView, CompactContent,
// WingView, PocketView, ClipboardShelfView, the themes' own renderer) and the tour's springs (`morph`, `StageIsland`).
// Rendered offscreen at 2× into dir/web-loops/<name>.mp4 (ONLY=prefix renders a subset). Neutral fixtures only.
extension Snapshot {
  @MainActor static func webLoops(to dir: URL) {
    let out = dir.appendingPathComponent("web-loops")
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let m = DemoData.model
    neutralFixtures(m)
    WebLoops.prepare(m)
    let only = ProcessInfo.processInfo.environment["ONLY"]
    for loop in WebLoops.all(m) where only == nil || loop.name.hasPrefix(only!) {
      m.recognition = .idle; Prefs.shared.songRecognition = false; Prefs.shared.mirrorOn = false; m.timerMode = .timer; m.notesList = false
      let fps = 30.0, n = Int(loop.duration * fps), started = Date()
      let url = out.appendingPathComponent("\(loop.name).mp4")
      WebLoops.h = loop.h
      writeMP4(url: url, width: Int(WebLoops.width * 2), height: Int(loop.h * 2), count: n, fps: Int32(fps), bitrate: 16_000_000) { i in
        let t = Double(i) / fps
        let r = ImageRenderer(content: loop.view(t).frame(width: WebLoops.width, height: loop.h)
          .environment(\.demoClock, t).environment(\.colorScheme, .dark))
        r.scale = 2
        return r.cgImage
      }
      print(String(format: "%@ %d frames in %.1f s", url.lastPathComponent, n, Date().timeIntervalSince(started)))
    }
  }
}

@MainActor enum WebLoops {
  /// Wide and short, cropped round the notch: the island fills the frame. Each loop picks its height (2× pixels).
  static let width: CGFloat = 640
  static var h: CGFloat = 240
  static let cx: CGFloat = 320
  struct Loop {
    let name: String; let duration: Double; var h: CGFloat = 240; let view: (Double) -> AnyView
    init(name: String, duration: Double, h: CGFloat = 240, view: @escaping (Double) -> AnyView) { self.name = name; self.duration = duration; self.h = h; self.view = view }
  }

  /// Pictures that need the real AppKit view tree (the clipboard shelf's search field), and the themes' renders.
  static var clip: [String: NSImage] = [:]
  /// Open islands whose cards scroll or edit (agents, downloads, notes): ImageRenderer can't draw those, AppKit can.
  static var open: [String: NSImage] = [:]
  static var looks: [(String, NSImage)] = []
  static let lookSize = CGSize(width: 460, height: 110)

  static func prepare(_ m: AppModel) {
    func image(_ rep: NSBitmapImageRep) -> NSImage { let i = NSImage(size: rep.size); i.addRepresentation(rep); return i }
    let shelfSize = CGSize(width: 1000, height: ClipboardShelf.height)
    for (key, query, kind) in [("all", "", nil), ("links", "", ClipItem.Kind.link), ("c", "c", nil), ("ca", "ca", nil), ("caf", "caf", nil), ("cafe", "café", nil)]
      as [(String, String, ClipItem.Kind?)] {
      m.clipQuery = query; m.clipKind = kind
      clip[key] = image(Snapshot.bitmap(ClipboardShelfView(app: m).frame(width: shelfSize.width, height: shelfSize.height), size: shelfSize, dark: true, scale: 3))
    }
    m.clipQuery = ""; m.clipKind = nil
    func openShot(_ key: String, _ w: [WidgetKind]) {
      let l = stageLayout(w), s = l.shape(.open), size = CGSize(width: s.width, height: s.height)
      let v = OpenView(model: demoIsland(l, app: m), app: m, actions: Actions(), widgets: w, size: .standard)
        .frame(width: s.width, height: s.height, alignment: .top).environment(\.demoClock, 1.3).environment(\.islandOpen, false)
      open[key] = image(Snapshot.bitmap(v, size: size, dark: true, scale: 3))
    }
    let ag = boards(m)
    use(m, ag.ask); openShot("agents-ask", [.agents])
    use(m, ag.approved); openShot("agents-ok", [.agents])
    m.notesList = false; openShot("notes", [.notes])
    m.notesList = true; openShot("notes-list", [.notes]); m.notesList = false
    for i in 0..<12 { m.downloads[0].bytes = dlBytes(Double(i) * 0.55); openShot("dl-\(i)", [.downloads]) }
    // Every look on the live music activity, through the themes' own renderer (behind, the island, in front).
    let s = stageLayout([.music]).shape(.closed), art = Art(scale: 3)
    let picks: [ThemeChoice] = [.everyday(.classic), .everyday(.glow), .everyday(.clean), .everyday(.playful)] + ChristmasLook.allCases.map(ThemeChoice.christmas)
    for look in picks {
      Prefs.shared.theme = look
      m.themeAccent = Scenes.accent(look).map { NSColor(srgbRed: $0.0 / 255, green: $0.1 / 255, blue: $0.2 / 255, alpha: 1) }
      let img = Decor.thumbnail(look, art: art, shape: s, size: lookSize, scale: 4, sky: false)
      looks.append((look.title, NSImage(cgImage: img, size: lookSize)))
    }
    Prefs.shared.theme = .default; m.themeAccent = nil
  }

  static func dlBytes(_ t: Double) -> Int64 { Int64(1_210_000_000 + 690_000_000 * min(1, t / 6.4)) }

  // MARK: Pieces

  /// Wallpaper and a menu bar at the island's scale `k` (no logos), the content on top.
  struct WStage<Content: View>: View {
    var k: CGFloat = 1
    var bar: CGFloat = 32
    var dim = false
    @ViewBuilder var content: Content
    var body: some View {
      ZStack(alignment: .top) {
        Wallpaper(dim: dim)
        HStack {
          HStack(spacing: 14 * k) { Text("Finder").bold(); Text("File"); Text("Edit"); Text("View") }
          Spacer()
          HStack(spacing: 12 * k) { Image(systemName: "wifi"); Image(systemName: "battery.75percent"); Text("10:05") }
        }
        .font(.system(size: 13 * k)).foregroundStyle(.white.opacity(0.92)).padding(.horizontal, 16 * k).frame(width: WebLoops.width, height: bar * k)
        content
      }
      .frame(width: WebLoops.width, height: WebLoops.h)
      .clipped()
      .environment(\.colorScheme, .dark)
    }
  }

  /// A quiet caption in a corner (not app UI): which setting the clip shows.
  struct Caption: View {
    let text: String
    var body: some View {
      Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.7)).shadow(color: .black.opacity(0.4), radius: 3)
        .padding(.leading, 16).padding(.bottom, 12).frame(width: WebLoops.width, height: WebLoops.h, alignment: .bottomLeading)
    }
  }
  /// A point given for the island at scale 1, moved to where it is at scale `k` (the island grows from the top centre).
  static func at(_ k: CGFloat, _ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: cx + (x - cx) * k, y: y * k) }

  /// Content opacity for a morph; a live activity keeps its content through its own hover swell.
  static func shown(_ m: (from: IslandState, to: IslandState, p: Double)) -> Double {
    let pill: Set<IslandState> = [.compact, .compactPeek]
    if pill.contains(m.from) && pill.contains(m.to) { return 1 }
    return fade(m)
  }
  static func swell(_ m: (from: IslandState, to: IslandState, p: Double)) -> CGFloat {
    m.to == .compactPeek ? 1 + 0.05 * CGFloat(m.p) : m.from == .compactPeek && m.to == .compact ? 1.05 - 0.05 * CGFloat(m.p) : 1
  }
  static func isWing(_ m: (from: IslandState, to: IslandState, p: Double)) -> Bool { m.to == .wing || (m.from == .wing && m.to != .open && m.p < 0.5) }
  static func notch(_ k: CGFloat) -> CGPoint { CGPoint(x: cx + 8, y: 14 * k) }

  /// An island at scale `k`: the open view, a pop-up or a live activity, picked by the morph.
  @ViewBuilder static func island(_ l: IslandLayout, _ m: (from: IslandState, to: IslandState, p: Double), app: AppModel, widgets: [WidgetKind], k: CGFloat = 1,
                                  wing: Wing? = nil, compact: AppModel.Compact? = nil, glass: Bool = false, openImage: NSImage? = nil) -> some View {
    let w = wing.map { WingView.side(for: $0) }, c = compact.map { CompactContent.side(for: $0, app: app) }
    let side = isWing(m) ? w : (c ?? w)
    StageIsland(layout: l, from: m.from, to: m.to, p: m.p, contentOpacity: shown(m), glass: glass, k: k, side: side) {
      if showsOpen(m), let openImage {
        Image(nsImage: openImage).resizable().frame(width: l.shape(.open).width, height: l.shape(.open).height)
      } else if showsOpen(m) {
        OpenView(model: demoIsland(l, app: app), app: app, actions: Actions(), widgets: widgets, size: .standard)
      } else if isWing(m), let wing {
        WingView(wing: wing, coreWidth: l.core.width, height: l.core.height)
      } else if let compact {
        CompactContent(model: demoIsland(l, compact: compact, app: app), app: app).scaleEffect(swell(m), anchor: .top)
      }
    }
  }

  static func boards(_ m: AppModel) -> (editing: AgentBoard, ask: AgentBoard, approved: AgentBoard, done: AgentBoard) {
    let t = DemoData.now
    func board(_ k: AgentEventKind, codexDone: Bool) -> AgentBoard {
      var b = AgentBoard()
      b.apply(AgentEvent(agent: .codex, kind: .working, session: "c1", project: "payments", detail: "Thinking"), now: t.addingTimeInterval(-600))
      for i in 0..<6 { b.apply(AgentEvent(agent: .codex, kind: .working, session: "c1", tool: "Edit", detail: "routes.ts"), now: t.addingTimeInterval(-590 + Double(i) * 60)) }
      if codexDone { b.apply(AgentEvent(agent: .codex, kind: .done, session: "c1"), now: t.addingTimeInterval(-2)) }
      b.apply(AgentEvent(agent: .claude, kind: .working, session: "a2", project: "checkout", detail: "Thinking"), now: t.addingTimeInterval(-95))
      if k == .approval {
        b.apply(AgentEvent(agent: .claude, kind: .approval, session: "a2", tool: "Bash", detail: "make release", request: String(repeating: "a", count: 32)), now: t.addingTimeInterval(-4))
      } else {
        b.apply(AgentEvent(agent: .claude, kind: .working, session: "a2", tool: k == .working ? "Edit" : "Bash", detail: k == .working ? "Cart.swift" : "make release"),
                now: t.addingTimeInterval(-4))
      }
      return b
    }
    return (board(.working, codexDone: false), board(.approval, codexDone: false), board(.done, codexDone: false), board(.done, codexDone: true))
  }
  static func use(_ m: AppModel, _ b: AgentBoard) { m.agents = b; m.agentLive = b.compact { _ in true }; m.agentLiveCount = b.activeCount { _ in true } }

  // MARK: The loops

  static func all(_ m: AppModel) -> [Loop] {
    let ag = boards(m)
    return [
      // Music: the live activity with its bars, opened by resting on it; a two-finger swipe skips the song.
      Loop(name: "music", duration: 9.4) { t in
        let l = stageLayout([.music]), k: CGFloat = 1.06, next = Wing(symbol: "forward.fill", label: "Next", value: AppModel.Player.music.rawValue, seconds: 1, kind: .music)
        let mm = morph(t, [(0, .closed), (0.4, .compact), (2.15, .compactPeek), (2.45, .open), (5.9, .compact), (7.0, .wing), (8.3, .compact)])
        let cur = t < 2.1 ? mix(CGPoint(x: 520, y: 260), notch(k), smooth(ramp(t, 1.1, 2.05)))
          : t < 5.3 ? mix(notch(k), at(k, 330, 168), smooth(ramp(t, 3.0, 3.6))) : mix(at(k, 330, 168), CGPoint(x: 540, y: 270), smooth(ramp(t, 5.3, 5.8)))
        return AnyView(WStage(k: k) {
          island(l, mm, app: m, widgets: [.music], k: k, wing: next, compact: .music)
          Cursor(at: cur, opacity: inOut(t, 1.0, 5.9))
          Fingers(at: CGPoint(x: lerp(390, 250, smooth(ramp(t, 6.4, 6.95))), y: 19), opacity: inOut(t, 6.3, 7.15))
        })
      },
      // Song recognition: "What's playing?" listens, then names the song.
      Loop(name: "recognition", duration: 8) { t in
        let l = stageLayout([.music]), k: CGFloat = 1.06, found = Wing(symbol: "music.note", label: "Golden Hour", value: "Mira Vale", tint: .green, seconds: 3, kind: .music)
        Prefs.shared.songRecognition = true
        m.recognition = t < 1.75 ? .idle : t < 4.0 ? .listening : .found(title: "Golden Hour", artist: "Mira Vale", link: nil)
        let mm = morph(t, [(0, .closed), (0.3, .open), (6.0, .wing), (7.4, .closed)])
        return AnyView(WStage(k: k) {
          island(l, mm, app: m, widgets: [.music], k: k, wing: found)
          Cursor(at: mix(CGPoint(x: 540, y: 260), at(k, 520, 76), smooth(ramp(t, 0.8, 1.5))), pressed: t > 1.55 && t < 1.75, opacity: inOut(t, 0.7, 3.0))
        })
      },
      // Pop-ups for the Mac itself: volume, charging, Focus, unlocking, low battery.
      Loop(name: "popups", duration: 9.6, h: 120) { t in
        let l = stageLayout([.music]), k: CGFloat = 1.4, slot = min(4, Int(t / 1.92)), lt = t - Double(slot) * 1.92
        let level = 0.3 + 0.45 * smooth(ramp(lt, 0.3, 1.2))
        let ws: [Wing] = [Wing(symbol: level > 0.66 ? "speaker.wave.3.fill" : "speaker.wave.2.fill", label: "Volume", value: "\(Int(level * 100)) %", level: level),
                          PowerSnapshot.wing(from: .init(onAC: false, charging: false, charged: false, percent: 64), to: .init(onAC: true, charging: true, charged: false, percent: 64))!,
                          focusWing(on: true), unlockWing,
                          PowerSnapshot.wing(from: .init(onAC: false, charging: false, charged: false, percent: 21), to: .init(onAC: false, charging: false, charged: false, percent: 20))!]
        let mm = morph(lt, [(0, .closed), (0.15, .wing), (1.6, .closed)])
        return AnyView(WStage(k: k) { island(l, mm, app: m, widgets: [.music], k: k, wing: ws[slot]) })
      },
      // Devices: headphones with their model icon, a mouse's battery ring, a keyboard running low, the microphone in use.
      Loop(name: "devices", duration: 8.4, h: 120) { t in
        let l = stageLayout([.music]), k: CGFloat = 1.4, slot = min(3, Int(t / 2.1)), lt = t - Double(slot) * 2.1
        let ws: [Wing] = [bluetoothWing(name: "AirPods Pro", kind: .headphones, connected: true, vendorID: AppleAudio.vendor, productID: 0x2024),
                          { var w = AccessoryBattery.wing(name: "Magic Mouse", kind: .magicMouse, percent: 82, connected: true); w.ringFrom = w.level; return w }(),
                          { var w = AccessoryBattery.lowWing(name: "Magic Keyboard", kind: .keyboard, percent: 8); w.ringFrom = w.level; return w }(),
                          CaptureState.wing(from: .idle, to: CaptureState(mic: true, app: "Video call"))!]
        let mm = morph(lt, [(0, .closed), (0.15, .wing), (1.8, .closed)])
        return AnyView(WStage(k: k) { island(l, mm, app: m, widgets: [.music], k: k, wing: ws[slot]) })
      },
      // Shelf: drag a file to the notch, drop it on Keep, then convert images.
      Loop(name: "shelf", duration: 8.4, h: 250) { t in
        let l = stageLayout([.shelf, .music]), k: CGFloat = 1.02
        let saved = m.shelf
        if t < 2.0 { m.shelf = saved.filter { !$0.url.lastPathComponent.hasPrefix("Hero") } }
        defer { m.shelf = saved }
        let conv = Wing(symbol: "checkmark.circle.fill", label: "JPG · 2", value: "Saved", tint: .green)
        let mm = morph(t, [(0, .closed), (1.1, .open), (5.2, .closed), (5.9, .wing), (7.6, .closed)])
        let p1 = mix(CGPoint(x: 90, y: 250), CGPoint(x: 230, y: 130), smooth(ramp(t, 0.2, 1.5)))
        return AnyView(WStage(k: k) {
          StageIsland(layout: l, from: mm.from, to: mm.to, p: mm.p, contentOpacity: shown(mm), k: k, side: isWing(mm) ? WingView.side(for: conv) : nil) {
            if isWing(mm) { WingView(wing: conv, coreWidth: l.core.width, height: l.core.height) }
            else {
              VStack(spacing: 8) {
                TopRow(layout: l, app: m, actions: Actions()).frame(height: l.core.height)
                Group {
                  if t < 2.0 { DropTargets(target: t > 1.3 ? .shelf : nil) }
                  else {
                    HStack(spacing: IslandSize.gap) {
                      WidgetCard(kind: .shelf, app: m, actions: Actions()).frame(width: WidgetKind.shelf.width)
                      WidgetCard(kind: .music, app: m, actions: Actions())
                    }
                  }
                }
                .frame(height: IslandSize.rowHeight).padding(.horizontal, IslandSize.pad + IslandSize.ear)
              }
              .foregroundStyle(.white)
            }
          }
          if t < 2.0 { FileGhost(name: "Hero shot.heic").position(p1).opacity(ramp(t, 0.1, 0.3) * (1 - ramp(t, 1.8, 2.0))) }
          Cursor(at: t < 2.0 ? p1 + CGPoint(x: 12, y: 8) : mix(p1 + CGPoint(x: 12, y: 8), CGPoint(x: 540, y: 262), smooth(ramp(t, 3.6, 4.6))),
                 opacity: inOut(t, 0.1, 4.6))
        })
      },
      // Pocket: shake while dragging and a drop spot opens under the pointer.
      Loop(name: "pocket", duration: 7, h: 250) { t in
        let shake = t > 1.4 && t < 2.3 ? sin((t - 1.4) * 26) * 34 : 0
        let p2 = mix(CGPoint(x: 540, y: 270), CGPoint(x: 330, y: 70), smooth(ramp(t, 0.4, 1.4))) + CGPoint(x: shake, y: 0)
        let pocketIn = ramp(t, 2.3, 2.6), dropIn = t > 3.2, away = ramp(t, 5.9, 6.3)
        let pm = PocketModel(); pm.files = dropIn ? [URL(fileURLWithPath: "/Demo/Logo.png")] : []; pm.targeted = t > 2.6 && t < 3.2
        return AnyView(WStage {
          PocketView(model: pm).scaleEffect(1.0 * (0.85 + 0.15 * springy(pocketIn)), anchor: .top)
            .position(x: 330, y: 42 + PocketController.size.height / 2).opacity(pocketIn * (1 - away))
          if t < 3.3 { FileGhost(name: "Logo.png").position(p2).opacity(ramp(t, 0.2, 0.4) * (1 - ramp(t, 3.0, 3.3))) }
          Cursor(at: t < 3.6 ? p2 + CGPoint(x: 12, y: 8) : mix(p2 + CGPoint(x: 12, y: 8), CGPoint(x: 560, y: 270), smooth(ramp(t, 4.4, 5.2))),
                 opacity: inOut(t, 0.2, 5.4))
        })
      },
      // Clipboard history: Control-Option-V, the Links filter, a search, copy.
      Loop(name: "clipboard", duration: 9, h: 250) { t in
        let up = smooth(ramp(t, 1.2, 1.6)) * (1 - smooth(ramp(t, 6.7, 7.1)))
        let key = t < 3.3 ? "all" : t < 4.6 ? "links" : t < 4.85 ? "c" : t < 5.1 ? "ca" : t < 5.35 ? "caf" : "cafe"
        let l = stageLayout([.music]), copied = Wing(symbol: "doc.on.doc.fill", label: "Copied", value: "⌘V")
        let sh = ClipboardShelf.height * 0.62
        let mm = morph(t, [(0, .closed), (6.9, .wing), (8.3, .closed)])
        return AnyView(WStage(k: 1.4, dim: up > 0.5) {
          island(l, mm, app: m, widgets: [.music], k: 1.4, wing: copied)
          HStack(spacing: 8) { Keycap(text: "⌃", lit: t > 0.4 && t < 1.3); Keycap(text: "⌥", lit: t > 0.5 && t < 1.3); Keycap(text: "V", lit: t > 0.7 && t < 1.3) }
            .position(x: 320, y: 140).opacity(1 - ramp(t, 1.3, 1.6))
          Image(nsImage: WebLoops.clip[key]!).resizable().frame(width: 620, height: sh)
            .position(x: 320, y: 250 - sh / 2 - 6 + (1 - up) * 260)
          Cursor(at: t < 3.0 ? CGPoint(x: 560, y: 240) : t < 6.0 ? mix(CGPoint(x: 560, y: 240), CGPoint(x: 296, y: 64), smooth(ramp(t, 2.5, 3.2)))
                   : mix(CGPoint(x: 296, y: 64), CGPoint(x: 110, y: 150), smooth(ramp(t, 5.6, 6.1))),
                 pressed: (t > 3.1 && t < 3.3) || (t > 6.3 && t < 6.5), opacity: up)
        })
      },
      // Downloads: a ring beside the notch fills; open for the list; a pop-up when it lands.
      Loop(name: "downloads", duration: 8.6) { t in
        let l = stageLayout([.downloads]), k: CGFloat = 1.14
        m.downloads[0].bytes = dlBytes(t)
        let done = Wing(symbol: "arrow.down.circle.fill", label: "Downloaded", value: "Holiday photos.zip", tint: .green)
        let mm = morph(t, [(0, .closed), (0.3, .compact), (2.2, .compactPeek), (2.5, .open), (5.4, .compact), (6.6, .wing), (8.0, .closed)])
        return AnyView(WStage(k: k) {
          island(l, mm, app: m, widgets: [.downloads], k: k, wing: done, compact: .download, openImage: WebLoops.open["dl-\(min(11, Int(t / 0.55)))"])
          Cursor(at: t < 2.1 ? mix(CGPoint(x: 540, y: 260), notch(k), smooth(ramp(t, 1.2, 2.05))) : mix(notch(k), CGPoint(x: 560, y: 260), smooth(ramp(t, 4.6, 5.0))),
                 opacity: inOut(t, 1.1, 5.0))
        })
      },
      // AI agents: status beside the notch, approve a command from the island, a nudge when it's done.
      Loop(name: "agents", duration: 9.8) { t in
        let l = stageLayout([.agents]), k: CGFloat = 1.06
        use(m, t < 1.8 ? ag.editing : t < 5.0 ? ag.ask : t < 7.6 ? ag.approved : ag.done)
        let ask = Wing(symbol: DemoData.agent.symbol, label: "checkout", value: "Approve?", tint: .orange)
        let done = Wing(symbol: AgentKind.codex.symbol, label: "payments", value: "Done", tint: .green)
        let mm = morph(t, [(0, .closed), (0.4, .compact), (1.8, .wing), (3.0, .compact), (3.3, .compactPeek), (3.6, .open), (6.6, .compact), (7.6, .wing), (9.0, .closed)])
        return AnyView(WStage(k: k) {
          island(l, mm, app: m, widgets: [.agents], k: k, wing: t < 6.6 ? ask : done, compact: .agent, openImage: WebLoops.open[t < 5.0 ? "agents-ask" : "agents-ok"])
          Cursor(at: t < 3.3 ? mix(CGPoint(x: 560, y: 260), notch(k), smooth(ramp(t, 2.3, 3.2))) : mix(notch(k), at(k, 82, 122), smooth(ramp(t, 3.8, 4.6))),
                 pressed: t > 4.75 && t < 5.0, opacity: inOut(t, 2.2, 6.3))
        })
      },
      // Calendar: the next event waits beside the notch; open for the day and the month.
      Loop(name: "calendar", duration: 7.6) { t in
        let l = stageLayout([.calendar]), k: CGFloat = 1.14
        let mm = morph(t, [(0, .closed), (0.3, .compact), (2.0, .compactPeek), (2.3, .open), (6.2, .compact)])
        return AnyView(WStage(k: k) {
          island(l, mm, app: m, widgets: [.calendar], k: k, compact: .calendar)
          Cursor(at: t < 2.0 ? mix(CGPoint(x: 540, y: 260), notch(k), smooth(ramp(t, 1.0, 1.95))) : mix(notch(k), at(k, 420, 150), smooth(ramp(t, 3.0, 3.7))),
                 opacity: inOut(t, 0.9, 5.8))
        })
      },
      // Timer: a one-tap preset, the ring counting down, the time beside the notch, then Done.
      Loop(name: "timer", duration: 9) { t in
        let l = stageLayout([.calendar, .timer]), k: CGFloat = 1.14
        m.timer = CountdownTimer(); m.timerMode = .timer
        if t > 1.65 && t < 6.8 { m.timer.start(seconds: 300, now: Date().addingTimeInterval(-(t - 1.65) * 4)) }
        m.tick = Date()
        let doneW = Wing(symbol: "timer", label: "Timer", value: "Done", tint: .green)
        let mm = morph(t, [(0, .closed), (0.3, .open), (4.4, .compact), (6.9, .wing), (8.4, .closed)])
        return AnyView(WStage(k: k) {
          island(l, mm, app: m, widgets: [.calendar, .timer], k: k, wing: doneW, compact: .timer)
          Cursor(at: mix(CGPoint(x: 560, y: 260), at(k, 492, 180), smooth(ramp(t, 0.6, 1.4))), pressed: t > 1.45 && t < 1.65, opacity: inOut(t, 0.5, 3.6))
        })
      },
      // Notes: several quick notes, the list, send one to Apple Notes.
      Loop(name: "notes", duration: 8) { t in
        let l = stageLayout([.notes]), k: CGFloat = 1.14, sent = Wing(symbol: "note.text", label: "Apple Notes", value: "Sent", tint: .green)
        let mm = morph(t, [(0, .closed), (0.3, .open), (5.6, .wing), (7.2, .closed)])
        return AnyView(WStage(k: k) {
          island(l, mm, app: m, widgets: [.notes], k: k, wing: sent, openImage: WebLoops.open[t > 2.4 && t < 4.6 ? "notes-list" : "notes"])
          Cursor(at: mix(CGPoint(x: 560, y: 260), at(k, 548, 62), smooth(ramp(t, 0.9, 2.0))), pressed: (t > 2.2 && t < 2.4) || (t > 5.2 && t < 5.4), opacity: inOut(t, 0.8, 5.5))
        })
      },
      // Camera mirror (a drawn stand-in here: the camera never runs outside the live island).
      Loop(name: "mirror", duration: 6) { t in
        Prefs.shared.mirrorOn = true
        let l = stageLayout([.mirror, .calendar]), k: CGFloat = 1.14
        let mm = morph(t, [(0, .closed), (0.9, .peek), (1.2, .open), (4.8, .closed)])
        return AnyView(WStage(k: k) {
          island(l, mm, app: m, widgets: [.mirror, .calendar], k: k)
          Cursor(at: t < 1.0 ? mix(CGPoint(x: 540, y: 260), notch(k), smooth(ramp(t, 0.1, 0.9))) : mix(notch(k), CGPoint(x: 560, y: 270), smooth(ramp(t, 4.1, 4.5))),
                 opacity: inOut(t, 0, 4.5))
        })
      },
      // Two live activities at once: the next event in the pill, a stopwatch in its bubble; then the mic, then a hotspot.
      Loop(name: "live", duration: 11) { t in
        let l = stageLayout([.calendar, .timer]), k: CGFloat = 1.14
        m.timerMode = .stopwatch; m.stopwatch = Stopwatch(); m.stopwatch.start(now: Date().addingTimeInterval(-754 - t)); m.tick = Date()
        let mm = morph(t, [(0, .closed), (0.3, .compact), (4.4, .open), (7.0, .compact)])
        let kind: AppModel.Compact = t < 7.2 ? .calendar : t < 9.2 ? .capture : .hotspot
        let bubbleIn = t < 7.2 ? springProgress(t - 2.0, Motion.bubble) * (mm.to == .compact ? 1 : 0) : 0
        let side = CompactContent.side(for: kind, app: m)
        let pill = l.compactShape(side: side).width * k, d = l.core.height * k
        return AnyView(WStage(k: k) {
          StageIsland(layout: l, from: mm.from, to: mm.to, p: mm.p, contentOpacity: fade(mm), k: k, side: side) {
            if showsOpen(mm) { OpenView(model: demoIsland(l, app: m), app: m, actions: Actions(), widgets: [.calendar, .timer], size: .standard) }
            else { CompactContent(model: demoIsland(l, compact: kind, app: m), app: m).id(kind) }
          }
          Circle().fill(.black).frame(width: d, height: d)
            .overlay(LiveGlyph(kind: .stopwatch, app: m).scaleEffect(k).foregroundStyle(.white).opacity(ramp(bubbleIn, 0.6, 1)))
            .position(x: cx + pill / 2 - d / 2 + (7 * k + d) * bubbleIn, y: d / 2)
            .opacity(bubbleIn > 0.01 ? 1 : 0)
        })
      },
      // Looks: everyday and Christmas, each through the themes' own renderer.
      Loop(name: "themes", duration: Double(looks.count) * 1.1, h: 150) { t in
        let i = min(looks.count - 1, Int(t / 1.1)), lt = t - Double(i) * 1.1, k: CGFloat = 1.4
        let prev = looks[(i + looks.count - 1) % looks.count]
        return AnyView(WStage(k: k) {
          Image(nsImage: prev.1).resizable().frame(width: lookSize.width * k, height: lookSize.height * k).frame(width: width).opacity(1 - smooth(ramp(lt, 0, 0.3)))
          Image(nsImage: looks[i].1).resizable().frame(width: lookSize.width * k, height: lookSize.height * k).frame(width: width).opacity(smooth(ramp(lt, 0, 0.3)))
          Caption(text: looks[i].0)
        })
      },
      // Make it yours: black or glass, widgets in any order (the island itself changes).
      Loop(name: "look", duration: 9) { t in
        let l = stageLayout([.music, .calendar]), k: CGFloat = 0.9
        let glass = t > 1.8 && t < 4.0
        let order: [WidgetKind] = t < 5.6 ? [.music, .calendar] : [.calendar, .music]
        return AnyView(WStage(k: k) {
          StageIsland(layout: l, to: .open, p: 1, glass: glass, k: k) {
            OpenView(model: demoIsland(l), app: m, actions: Actions(), widgets: order, size: .standard)
          }
          Caption(text: t < 1.8 || (t >= 4.0 && t < 5.6) ? "Black" : t < 4.0 ? "Glass" : "Your order")
        })
      },
      // Any display: a notch-shaped pill where there is no notch; per display Show, Only on hover or Off; quiet in full screen.
      Loop(name: "displays", duration: 9.4) { t in
        let k: CGFloat = 0.9
        let lg = IslandLayout(screen: ScreenInfo(id: 4, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1050),
                                                 safeAreaTop: 0, auxLeftWidth: nil, auxRightWidth: nil, isBuiltin: false),
                              config: IslandConfig(openSize: IslandSize.standard.openSize(for: WidgetLayout([.music, .calendar]), notchHeight: 30), restPill: t < 4.6))
        let mm = morph(t, [(0, .closed), (1.3, .peek), (1.6, .open), (3.9, .closed), (5.9, .open), (7.0, .closed)])
        return AnyView(WStage(k: k, bar: 30) {
          StageIsland(layout: lg, from: mm.from, to: mm.to, p: mm.p, contentOpacity: shown(mm), k: k) {
            if showsOpen(mm) { OpenView(model: demoIsland(lg), app: m, actions: Actions(), widgets: [.music, .calendar], size: .standard) }
          }
          .opacity(lg.drawsCore || mm.to != .closed ? 1 : mm.from == .closed ? 0 : 1 - smooth(ramp(mm.p, 0.55, 1)))   // hover-only: fades out as it closes, nothing at rest (no zero-width sliver)
          Cursor(at: t < 1.3 ? mix(CGPoint(x: 540, y: 260), notch(k), smooth(ramp(t, 0.4, 1.25)))
                   : t < 4.6 ? mix(notch(k), CGPoint(x: 560, y: 260), smooth(ramp(t, 3.4, 3.8)))
                   : mix(CGPoint(x: 560, y: 260), CGPoint(x: 330, y: 3), smooth(ramp(t, 4.9, 5.8))),
                 opacity: inOut(t, 0.3, 3.8) + inOut(t, 4.8, 6.9))
          Caption(text: t < 4.6 ? "External display · Show" : t < 7.6 ? "Only on hover" : "Full screen · quiet")
        })
      },
    ]
  }
}
#endif
