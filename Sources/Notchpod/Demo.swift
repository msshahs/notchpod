import AppKit
import NotchpodCore
import SwiftUI
import UniformTypeIdentifiers

/// Sample content for the tour, the Settings previews when nothing is live, and the offscreen snapshots.
/// Invented names only; nothing is read from the user's Mac.
@MainActor enum DemoData {
  static let agent: AgentKind = .claude   // the agent shown in demos, renders and measurements
  static let now: Date = {
    var c = Calendar.current.dateComponents([.year, .month, .day], from: Date()); c.hour = 10; c.minute = 5
    return Calendar.current.date(from: c) ?? Date()
  }()

  static let model: AppModel = {
    let m = AppModel()
    m.power = PowerSnapshot(onAC: true, charging: true, charged: false, percent: 82)
    m.nowPlaying = NowPlaying(title: "Sunset Lines", artist: "Pale Harbor", playing: true, source: "Music")
    m.player = .music; m.sourceName = "Music"; m.sourceBundleID = "com.apple.Music"
    m.artwork = artwork()
    m.artworkTint = m.artwork.flatMap(ArtworkTint.from)
    m.duration = 214; m.positionAt = (71, Date())
    m.musicControl = .allowed
    m.calendarAccess = .allowed
    m.clipboardAccess = .allowed
    let day = Calendar.current.startOfDay(for: now)
    func at(_ h: Double) -> Date { day.addingTimeInterval(h * 3600) }
    m.events = [
      AgendaEvent(id: "1", title: "Design review", start: at(10.5), end: at(11.25), allDay: false, colorHex: 0x5AC8FA),
      AgendaEvent(id: "2", title: "Lunch with Sam", start: at(13), end: at(14), allDay: false, colorHex: 0xFF9F43),
      AgendaEvent(id: "3", title: "Ship Notchpod v1", start: at(16), end: at(17), allDay: false, colorHex: 0xB7F34A),
      AgendaEvent(id: "4", title: "Yoga", start: at(24 * 2 + 8), end: at(24 * 2 + 9), allDay: false, colorHex: 0xFF6FAE),
      AgendaEvent(id: "5", title: "Trip", start: at(24 * 6), end: at(24 * 8), allDay: true, colorHex: 0xA78BFA),
    ]
    m.selectedDay = now
    m.clock = { now }
    m.shelf = ["Brief.pdf", "Hero shot.heic", "Notes.txt", "Logo.png"].map { ShelfFile(url: URL(fileURLWithPath: "/Demo/\($0)")) }
    let c: [(ClipItem.Kind, String, String, Double)] = [
      (.link, "https://developer.apple.com/design/human-interface-guidelines", "Safari", 40),
      (.text, "Meet at the café on 5th at 6 — I'll bring the prints.", "Messages", 300),
      (.color, "#B7F34A", "Figma", 900),
      (.file, "/Users/you/Desktop/Hero shot.heic\n/Users/you/Desktop/Logo.png", "Finder", 3_000),
      (.text, "let island = IslandLayout(screen: main)", "Xcode", 7_200),
      (.link, "https://notchpod.app", "Notes", 20_000),
    ]
    var h = ClipHistory()
    for (k, t, a, age) in c.reversed() { h.add(ClipItem(kind: k, text: t, date: Date().addingTimeInterval(-age), sourceApp: a), limit: 50, retention: .forever, now: Date()) }
    h.togglePin(h.items[2].id)
    m.clips = h
    agentDemo(m, approved: false)
    m.downloads = [DownloadItem(file: "Xcode_27.xip.download", name: "Xcode_27.xip", bytes: 4_210_000_000, total: 7_900_000_000, rate: 38_000_000),
                   DownloadItem(file: "design-assets.zip.crdownload", name: "design-assets.zip", bytes: 182_000_000, total: nil, rate: 12_400_000)]
    m.downloadsFolder = "Downloads"
    m.notes = NotesStore(notes: [
      Note(text: "Call Sam about the prints\nBuy oat milk\nShip Notchpod 1.1 🎉", created: now.addingTimeInterval(-600)),
      Note(text: "Gift ideas\nRecord player for Mia\nThe blue scarf from the market", created: now.addingTimeInterval(-7_200)),
      Note(text: "Wi-Fi at the studio\nNetwork: Loft-5G", created: now.addingTimeInterval(-86_400)),
      Note(text: "Book club\nChapter 7 by Thursday", created: now.addingTimeInterval(-3 * 86_400)),
      Note(text: "Packing list\nCharger, passport, headphones", created: now.addingTimeInterval(-9 * 86_400)),
    ])
    return m
  }()

  /// Three invented sessions: one editing, one asking to run a build (approved: back to work), one finished.
  static func agentDemo(_ m: AppModel, approved: Bool) {
    var b = AgentBoard(); let t = now
    b.apply(AgentEvent(agent: .codex, kind: .working, session: "c1", project: "api", tool: "Read", detail: "routes.ts", app: "com.googlecode.iterm2"), now: t.addingTimeInterval(-600))
    for i in 0..<9 { b.apply(AgentEvent(agent: .codex, kind: .working, session: "c1", tool: "Edit", detail: "routes.ts"), now: t.addingTimeInterval(-590 + Double(i) * 50)) }
    b.apply(AgentEvent(agent: .codex, kind: .done, session: "c1"), now: t.addingTimeInterval(-120))
    b.apply(AgentEvent(agent: .claude, kind: .working, session: "a2", project: "website", detail: "Thinking", app: "com.apple.Terminal"), now: t.addingTimeInterval(-95))
    b.apply(AgentEvent(agent: .claude, kind: approved ? .working : .approval, session: "a2", tool: "Bash", detail: "npm run build",
                       request: approved ? nil : String(repeating: "a", count: 32)), now: t.addingTimeInterval(-4))
    b.apply(AgentEvent(agent: .claude, kind: .working, session: "a1", project: "notchpod", detail: "Thinking", app: "com.microsoft.VSCode"), now: t.addingTimeInterval(-252))
    for i in 0..<14 { b.apply(AgentEvent(agent: .claude, kind: .working, session: "a1", tool: i % 3 == 0 ? "Read" : "Edit", detail: "IslandViews.swift"), now: t.addingTimeInterval(-250 + Double(i) * 17)) }
    for (k, h) in ["h1", "h2"].enumerated() {   // two helpers (sub-agents) at work in that session
      b.apply(AgentEvent(agent: .claude, kind: .helperStart, session: "a1", detail: "Explore", helper: h), now: t.addingTimeInterval(-200 + Double(k) * 30))
    }
    m.agents = b
    m.agentLive = b.compact { _ in true }
    m.agentLiveCount = b.activeCount { _ in true }
  }
  static let agentsApproved: AppModel = { let m = AppModel(); m.clock = { now }; agentDemo(m, approved: true); return m }()

  /// Album art drawn in code with Core Graphics: a dusk gradient with a sun and lines. (Not ImageRenderer: its first
  /// use costs ~150 MB of graphics memory, measured with `-memoryProbe YES`.)
  static func artwork() -> NSImage? {
    NSImage(size: NSSize(width: 160, height: 160), flipped: true) { r in
      let g = NSGradient(colors: [NSColor(hex: 0xFF8A5B), NSColor(hex: 0xC2417A), NSColor(hex: 0x2B2A6B)])
      g?.draw(in: r, angle: 90)
      NSColor(hex: 0xFFD27A).setFill()
      NSBezierPath(ovalIn: NSRect(x: 49, y: 63, width: 62, height: 62)).fill()
      NSColor(hex: 0x2B2A6B, alpha: 0.85).setFill()
      for i in 0..<4 { NSBezierPath(rect: NSRect(x: 0, y: 112 + CGFloat(i) * 11, width: 160, height: 3 + CGFloat(i))).fill() }
      return true
    }
  }

  static func fileIcon(_ url: URL) -> NSImage {
    let ext = url.pathExtension.lowercased()
    if let i = icons[ext] { return i }
    let i = FileIcons.small(NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data))
    icons[ext] = i
    return i
  }
  private static var icons: [String: NSImage] = [:]
}

extension EnvironmentValues {
  /// The tour window is on screen, uncovered and frontmost. Demos play only then.
  @Entry var demoVisible = true
  /// Snapshots and loop exports: render demos at this time instead of playing them.
  @Entry var demoTime: Double?
  /// Inside a demo: the scene time, so live parts (music bars) are drawn from it instead of Core Animation.
  @Entry var demoClock: Double?
}

/// Plays a demo, a pure function of time, on a continuous loop while the tour window is visible and frontmost.
/// Hidden, covered or minimised: no clock runs at all (a still frame). Low Power Mode: 30 fps.
/// Reduce Motion: a slow storyboard of key frames that cross-fade, still looping.
struct DemoClock<Content: View>: View {
  let duration: Double
  let keyframes: [Double]
  @ViewBuilder let content: (Double) -> Content
  @Environment(\.demoVisible) private var visible
  @Environment(\.demoTime) private var fixed
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var start = Date()

  var body: some View {
    Group {
      if let fixed {
        frame(fixed.truncatingRemainder(dividingBy: duration))
      } else if !visible {
        frame(keyframes.last ?? 0)
      } else if reduceMotion {
        TimelineView(.periodic(from: start, by: 2.2)) { ctx in   // energy-ok: tour window visible only
          let i = Int(ctx.date.timeIntervalSince(start) / 2.2) % keyframes.count
          ZStack { frame(keyframes[i]).id(i).transition(.opacity) }
            .animation(.easeInOut(duration: 0.6), value: i)
        }
      } else {
        TimelineView(.animation(minimumInterval: ProcessInfo.processInfo.isLowPowerModeEnabled ? 1 / 30 : 1 / 60)) { ctx in   // energy-ok: tour window visible only
          frame(ctx.date.timeIntervalSince(start).truncatingRemainder(dividingBy: duration))
        }
      }
    }
    .onChange(of: visible) { _, v in if v { start = Date() } }
  }
  private func frame(_ t: Double) -> some View { content(t).environment(\.demoClock, t) }
}

// MARK: - Motion helpers (pure functions of time)

func ramp(_ t: Double, _ a: Double, _ b: Double) -> Double { min(1, max(0, (t - a) / (b - a))) }
func smooth(_ x: Double) -> Double { x * x * (3 - 2 * x) }
/// A spring-like ease with a small overshoot (≈2 %), close to the island's grow spring.
func springy(_ x: Double) -> Double {
  guard x < 1 else { return 1 }
  let e = 1 - pow(1 - x, 3)
  return e + sin(x * .pi) * 0.06 * x
}
func lerp(_ a: CGFloat, _ b: CGFloat, _ x: Double) -> CGFloat { a + (b - a) * CGFloat(x) }
func mix(_ a: CGPoint, _ b: CGPoint, _ x: Double) -> CGPoint { CGPoint(x: lerp(a.x, b.x, x), y: lerp(a.y, b.y, x)) }
/// In for `a…a+0.25`, out for `b-0.3…b`.
func inOut(_ t: Double, _ a: Double, _ b: Double) -> Double { ramp(t, a, a + 0.25) * (1 - ramp(t, b - 0.3, b)) }

/// Music bars drawn from a time value (demos and snapshots; the live island uses Core Animation).
struct DemoBars: View {
  var t: Double
  var playing = true
  var count = 4
  var color: Color = Brand.accent
  var body: some View {
    GeometryReader { g in
      let n = CGFloat(count), gap = max(1, g.size.width * 0.12), w = (g.size.width - gap * (n - 1)) / n
      HStack(alignment: .bottom, spacing: gap) {
        ForEach(0..<count, id: \.self) { i in
          let k = playing ? 0.3 + 0.7 * abs(sin(t * [7.1, 9.3, 6.2, 8.4][i % 4] + Double(i))) : [0.35, 0.6, 0.45, 0.3][i % 4]
          Capsule().fill(color).frame(width: w, height: g.size.height * k)
        }
      }
      .frame(width: g.size.width, height: g.size.height, alignment: .bottom)
    }
  }
}
