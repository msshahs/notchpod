import AppKit
import NotchpodCore
import ServiceManagement
import SwiftUI

/// Tour state shared with the app.
@MainActor @Observable final class TourModel {
  var page: TourPage = .welcome
  var forward = true
  var visible = false   // window on screen, uncovered and key: demos animate only then
  func restart() { page = .welcome; forward = true }
  func next() { forward = true; page = TourPage(rawValue: page.rawValue + 1) ?? .done }
  func back() { forward = false; page = TourPage(rawValue: page.rawValue - 1) ?? .welcome }
  func go(_ p: TourPage) { forward = p.rawValue > page.rawValue; page = p }
  func skip() { if page.canSkip { go(.permissions) } }
}

struct TourView: View {
  let app: AppDelegate?
  let tour: TourModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @FocusState private var focused: Bool
  static let size = CGSize(width: 780, height: 660)

  var body: some View {
    let p = tour.page
    ZStack {
      TourBackground()
      VStack(spacing: 0) {
        Group {
          TourStage(page: p, app: app)
            .frame(width: 700, height: 340)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 20, y: 10)
            .padding(.top, 40)
          Spacer(minLength: 14)
          PageDots(count: TourPage.allCases.count, index: p.rawValue) { tour.go(TourPage(rawValue: $0)!) }.padding(.bottom, 16)
          VStack(spacing: 9) {
            Text(p.title).font(Brand.Font.display).multilineTextAlignment(.center)
            Text(p.text).font(Brand.Font.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
              .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 560)
          }
          .frame(height: 104, alignment: .top)
          extra(p).frame(height: 34)
        }
        .id(p)
        .transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: tour.forward ? .trailing : .leading).combined(with: .opacity),
                                                           removal: .opacity))
        // One primary button; Back and Skip small below it (the same layout as Daisywheel's tour).
        Button(p.primary) { primary() }
          .buttonStyle(BrandButtonStyle(prominent: true, wide: true)).keyboardShortcut(.defaultAction)
          .padding(.top, 6)
        HStack(spacing: 18) {
          if p != .welcome { Button("Back") { move(tour.back) }.keyboardShortcut("[", modifiers: .command) }
          if p.canSkip { Button(p == .welcome ? "Skip Tour" : "Skip to Setup") { move(tour.skip) } }
        }
        .buttonStyle(.plain).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.secondary)
        .frame(height: 34)
        .padding(.bottom, 14)
      }
    }
    .frame(width: Self.size.width, height: Self.size.height)
    .environment(\.demoVisible, tour.visible)
    // Return = the primary button, Esc = Skip, ← or ⌘[ = Back, → = next.
    .focusable().focusEffectDisabled().focused($focused)
    .onKeyPress(.rightArrow) { if p != .done { move(tour.next) }; return .handled }
    .onKeyPress(.leftArrow) { move(tour.back); return .handled }
    .onKeyPress(.escape) { move(tour.skip); return .handled }
    .onAppear { focused = true }
  }

  private func primary() { if tour.page == .done { app?.finishTour() } else { move(tour.next) } }
  private func move(_ f: () -> Void) { withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.35)) { f() } }

  @ViewBuilder private func extra(_ p: TourPage) -> some View {
    if p == .done, let app { LoginToggle(app: app) } else { Color.clear }
  }
}

private struct LoginToggle: View {
  let app: AppDelegate
  @State private var on = SMAppService.mainApp.status == .enabled
  var body: some View {
    Toggle("Open Notchpod when I log in", isOn: $on).toggleStyle(PodSwitch())
      .onChange(of: on) { _, v in _ = app.setLaunchAtLogin(v); on = SMAppService.mainApp.status == .enabled }
  }
}

struct PageDots: View {
  let count: Int
  let index: Int
  let go: (Int) -> Void
  var body: some View {
    HStack(spacing: 7) {
      ForEach(0..<count, id: \.self) { i in
        Button { go(i) } label: {
          Capsule().fill(i == index ? Brand.accentText : Color.primary.opacity(0.2)).frame(width: i == index ? 22 : 7, height: 7)
        }
        .buttonStyle(.plain).accessibilityLabel("Page \(i + 1) of \(count)").accessibilityAddTraits(i == index ? .isSelected : [])
      }
    }
    .animation(.spring(duration: 0.3), value: index)
  }
}

// MARK: - The stage: the top centre of a Mac screen at 0.8×, with the island drawn by the same outline as the app

let stageK: CGFloat = 0.72

@MainActor func stageLayout(_ widgets: [WidgetKind], wingStyle: WingStyle = .beside) -> IslandLayout {
  sampleLayout(config: IslandConfig(openSize: IslandSize.standard.openSize(for: WidgetLayout(widgets), notchHeight: 32), wingStyle: wingStyle))
}

struct TourStage: View {
  let page: TourPage
  let app: AppDelegate?
  var body: some View {
    Group {
      switch page {
      case .welcome: DemoClock(duration: 6.4, keyframes: [0.3, 1.6, 3.0, 5.6]) { WelcomeScene(t: $0) }
      case .open: DemoClock(duration: 9, keyframes: [0.8, 1.9, 4.8, 7.4]) { OpenScene(t: $0) }
      case .wings: DemoClock(duration: 9.2, keyframes: [1.2, 3.4, 5.6, 7.8]) { WingsScene(t: $0) }
      case .music: DemoClock(duration: 9.4, keyframes: [1.4, 3.6, 5.6, 8.0]) { MusicScene(t: $0) }
      case .shelf: DemoClock(duration: 10, keyframes: [0.9, 1.8, 2.8, 5.4, 6.5, 7.6]) { ShelfScene(t: $0) }
      case .clipboard: DemoClock(duration: 7.6, keyframes: [0.9, 2.4, 4.0, 5.6]) { ClipScene(t: $0) }
      case .live: DemoClock(duration: 10, keyframes: [1.0, 2.6, 4.6, 7.2, 8.8]) { LiveScene(t: $0) }
      case .notes: DemoClock(duration: 8, keyframes: [1.4, 3.4, 6.2]) { NotesScene(t: $0) }
      case .agents: DemoClock(duration: 11.6, keyframes: [1.0, 2.4, 4.0, 5.6, 7.3, 10.0]) { AgentsScene(t: $0) }
      case .look: DemoClock(duration: 11.4, keyframes: [1.0, 3.2, 5.4, 7.8, 9.6]) { LookScene(t: $0) }
      case .permissions: DemoClock(duration: 6, keyframes: [1.0, 3.0, 5.0]) { PrivacyScene(t: $0, app: app) }
      case .done: DemoClock(duration: 6, keyframes: [1.2, 2.6, 4.2]) { DoneScene(t: $0) }
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(label)
  }
  private var label: String {
    switch page {
    case .welcome: "Animation: the black notch grows into an island with music, shelf and calendar, then shrinks back."
    case .open: "Animation: the pointer rests on the notch and it opens; it closes when the pointer leaves; a two-finger swipe down opens it and up closes it."
    case .wings: "Animation: pop-ups grow beside the notch for volume, AirPods Pro, a Magic Mouse battery ring and unlocking."
    case .live: "Animation: the next event waits beside the notch; a stopwatch buds off into a small bubble; opened, the day and timer appear; then the microphone in use shows."
    case .music: "Animation: the closed notch shows artwork and moving bars; opened, it shows the player; then song recognition finds a song."
    case .shelf: "Animation: a file is dropped on the notch and kept on the shelf; then a dragged file is shaken and a Pocket opens under the pointer."
    case .notes: "Animation: the island opens with notes and the camera mirror; a note is sent to Apple Notes."
    case .clipboard: "Animation: Control-Option-V brings up the clipboard history along the bottom; the Links filter is chosen and a card is copied."
    case .agents: "Animation: Connect is clicked for Claude Code; its status then waits beside the notch; it asks for approval, the island opens with every session and Approve is clicked; then a Done pop-up."
    case .look: "Animation: the island switches between black and glass, the accent colour changes, widgets are dragged into a new order, then display and full-screen choices appear."
    case .permissions: "Animation: your data stays inside the Mac; a cloud outside is crossed out."
    case .done: "Animation: the island says Ready."
    }
  }
}

/// Wallpaper, a menu bar with items either side of the notch, and the content on top.
struct Stage<Content: View>: View {
  var dim = false
  var dock = true
  @ViewBuilder var content: Content
  var body: some View {
    ZStack(alignment: .top) {
      Wallpaper(dim: dim)
      HStack {
        HStack(spacing: 12) { Image(systemName: "apple.logo"); Text("Finder").bold() }
        Spacer()
        HStack(spacing: 10) { Image(systemName: "wifi"); Text("10:05") }
      }
      .font(.system(size: 11)).foregroundStyle(.white.opacity(0.9)).padding(.horizontal, 14).frame(height: 32 * stageK)
      if dock { Dock().frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 8) }
      content
    }
    .frame(width: 700, height: 340)
    .clipped()
    .environment(\.colorScheme, .dark)
  }
}

/// A quiet Dock suggestion at the bottom of the stage (no real app icons).
struct Dock: View {
  var body: some View {
    HStack(spacing: 7) {
      ForEach(Array([0x5AC8FA, 0xFF9F43, 0xB7F34A, 0xFF6FAE, 0xA78BFA, 0xF2F2F7, 0x4CD47E].enumerated()), id: \.offset) { _, c in
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .fill(LinearGradient(colors: [Color(hex: UInt32(c)), Color(hex: UInt32(c)).opacity(0.7)], startPoint: .top, endPoint: .bottom))
          .frame(width: 24, height: 24)
      }
    }
    .padding(6)
    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(.white.opacity(0.16)))
    .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(.white.opacity(0.2), lineWidth: 0.5))
    .opacity(0.85)
  }
}

/// Content fade for a morph: in over the last part of a grow, out at the start of a shrink, none at rest closed.
func fade(_ m: (from: IslandState, to: IslandState, p: Double)) -> Double {
  if m.to == .closed { return m.from == .closed ? 0 : 1 - ramp(m.p, 0, 0.3) }
  return ramp(m.p, Motion.contentStart, 1)
}

/// The open content stays while the island shrinks from open (the first step of the two-step collapse).
func showsOpen(_ m: (from: IslandState, to: IslandState, p: Double)) -> Bool { m.to == .open || (m.from == .open && m.to == .closed) }

/// The island between two states at progress `p` (may overshoot a little), content laid out at the target size.
struct StageIsland<Content: View>: View {
  let layout: IslandLayout
  var from: IslandState = .closed
  var to: IslandState
  var p: Double
  var contentOpacity: Double = 1
  var glass = false
  var k: CGFloat = stageK
  var side: CGFloat? = nil   // pop-ups and live activities: their content-sized side (as in the app)
  @ViewBuilder var content: Content
  var body: some View {
    let a = layout.shape(from, side: side), b = layout.shape(to, side: side)
    let w = lerp(a.width, b.width, p), h = lerp(a.height, b.height, p)
    let top = lerp(a.topRadius, b.topRadius, min(1, p)), bot = lerp(a.bottomRadius, b.bottomRadius, min(1, p))
    ZStack(alignment: .top) {
      // Glass in demos: the wallpaper shows through a dark tint below the notch row (the app adds a real blur).
      if glass { GlassShell(shape: ShapeSize(width: w, height: h, topRadius: top, bottomRadius: bot), notchHeight: layout.core.height) }
      else { IslandShape(top: top, bottom: bot).fill(Color.black) }
      // iPhone-style content: sharpens in place from a blur and a slightly smaller scale (Motion.blurIn, contentScale).
      content.environment(\.islandGlass, glass).frame(width: b.width, height: b.height, alignment: .top).opacity(contentOpacity)
        .blur(radius: contentOpacity < 1 ? Motion.blurIn * (1 - contentOpacity) : 0)
        .scaleEffect(Motion.contentScale + (1 - Motion.contentScale) * contentOpacity, anchor: .top)
        .frame(width: max(w, 1), height: max(h, 1), alignment: .top).clipShape(IslandShape(top: top, bottom: bot))
    }
    .frame(width: max(w, 1), height: max(h, 1))
    .shadow(color: .black.opacity(0.35 * min(1, p) * (to == .open ? 1 : 0)), radius: 14, y: 6)
    .scaleEffect(k, anchor: .top)
    .frame(height: max(h, 1) * k, alignment: .top)
  }
}

struct Cursor: View {
  var at: CGPoint
  var pressed = false
  var opacity: Double = 1
  var body: some View {
    Image(systemName: "cursorarrow").font(.system(size: 22, weight: .regular)).foregroundStyle(.white)
      .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
      .scaleEffect(pressed ? 0.85 : 1)
      .position(x: at.x + 6, y: at.y + 10).opacity(opacity)
  }
}

/// Two fingertips sliding, for swipe demos.
struct Fingers: View {
  var at: CGPoint
  var opacity: Double
  var body: some View {
    HStack(spacing: 10) { ForEach(0..<2, id: \.self) { _ in Circle().fill(.white.opacity(0.85)).frame(width: 16, height: 16).shadow(radius: 3) } }
      .position(at).opacity(opacity)
  }
}

/// Open/close progress for a list of (time, state) keyframes, with the app's iPhone-style springs (Motion.grow with a
/// small overshoot, Motion.collapse without) and its two-step collapse: open → notch, then out to the pill.
func morph(_ t: Double, _ keys: [(Double, IslandState)]) -> (from: IslandState, to: IslandState, p: Double) {
  var from = keys[0].1, to = keys[0].1, start = -1.0
  for (k, s) in keys where t >= k { from = to; to = s; start = k }
  guard start >= 0, from != to else { return (to, to, 1) }
  let x = t - start
  if from == .open && (to == .compact || to == .wing) {
    return x < Motion.collapseHandoff ? (.open, .closed, springProgress(x, Motion.collapse))
      : (.closed, to, springProgress(x - Motion.collapseHandoff, Motion.grow))
  }
  return (from, to, springProgress(x, to.rank > from.rank ? Motion.grow : Motion.collapse))
}

private let center = CGPoint(x: 350, y: 0)

// MARK: Scenes

private struct WelcomeScene: View {
  let t: Double
  var body: some View {
    let l = stageLayout([.music, .shelf, .calendar])
    let m = morph(t, [(0, .closed), (0.7, .open), (4.6, .closed)])
    Stage {
      StageIsland(layout: l, from: m.from, to: m.to, p: m.p, contentOpacity: fade(m)) {
        OpenView(model: demoIsland(l), app: DemoData.model, actions: Actions(), widgets: [.music, .shelf, .calendar], size: .standard)
      }
      PodMark(progress: ramp(t, 5.0, 5.8)).frame(width: 96).position(x: 350, y: 230).opacity(inOut(t, 4.9, 6.4))
    }
  }
}

private struct OpenScene: View {
  let t: Double
  var body: some View {
    let l = stageLayout([.music, .calendar])
    let m = morph(t, [(0, .closed), (1.15, .peek), (1.45, .open), (3.3, .closed), (5.0, .open), (6.4, .closed), (7.3, .wing), (8.4, .closed)])
    let cur = t < 1.0 ? mix(CGPoint(x: 560, y: 220), CGPoint(x: 352, y: 14), smooth(ramp(t, 0.1, 1.0)))
      : t < 3.0 ? CGPoint(x: 352, y: 14) : mix(CGPoint(x: 352, y: 14), CGPoint(x: 470, y: 250), smooth(ramp(t, 3.0, 3.6)))
    Stage {
      StageIsland(layout: l, from: m.from, to: m.to, p: m.p, contentOpacity: fade(m), side: m.to == .wing || m.from == .wing ? WingView.side(for: Wing(symbol: "backward.fill", label: "Previous", value: "Music")) : nil) {
        if m.to == .wing || (m.from == .wing && m.to == .closed) {
          WingView(wing: Wing(symbol: "backward.fill", label: "Previous", value: "Music"), coreWidth: l.core.width, height: l.core.height)
        } else {
          OpenView(model: demoIsland(l), app: DemoData.model, actions: Actions(), widgets: [.music, .calendar], size: .standard)
        }
      }
      Cursor(at: cur, opacity: 1 - ramp(t, 3.6, 3.9))
      Fingers(at: CGPoint(x: 350, y: lerp(18, 60, smooth(ramp(t, 4.3, 5.0)))), opacity: inOut(t, 4.2, 5.2))
      Fingers(at: CGPoint(x: 350, y: lerp(150, 60, smooth(ramp(t, 5.8, 6.4)))), opacity: inOut(t, 5.7, 6.6))
      Fingers(at: CGPoint(x: lerp(420, 280, smooth(ramp(t, 6.8, 7.3))), y: 22), opacity: inOut(t, 6.7, 7.5))
      Hint(text: t < 3.4 ? "Rest on the notch" : t < 5.6 ? "Swipe down" : t < 6.7 ? "Swipe up" : "Swipe left: previous song")
    }
  }
}

private struct Hint: View {
  let text: String
  var body: some View {
    Text(text).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
      .padding(.horizontal, 14).frame(height: 30).background(Capsule().fill(.black.opacity(0.45)))
      .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 58)
  }
}

private struct WingsScene: View {
  let t: Double
  static let airpods = bluetoothWing(name: "AirPods Pro", kind: .headphones, connected: true, vendorID: AppleAudio.vendor, productID: 0x2024)
  static let mouse = { var w = AccessoryBattery.wing(name: "Magic Mouse", kind: .magicMouse, percent: 82, connected: true); w.ringFrom = w.level; return w }()
  var body: some View {
    let l = stageLayout([.music])
    let m = morph(t, [(0, .closed), (0.4, .wing), (2.2, .closed), (2.6, .wing), (4.4, .closed), (4.8, .wing), (6.6, .closed), (7.0, .wing), (8.6, .closed)])
    let level = 0.3 + 0.45 * smooth(ramp(t, 0.8, 1.8))
    let w: Wing = t < 2.4 ? Wing(symbol: level > 0.66 ? "speaker.wave.3.fill" : "speaker.wave.2.fill", label: "Volume", value: "\(Int(level * 100)) %", level: level)
      : t < 4.6 ? Self.airpods : t < 6.8 ? Self.mouse : unlockWing
    let lit = [t > 0.8 && t < 1.8, t > 2.6 && t < 3.0, t > 4.8 && t < 5.2, t > 7.0 && t < 7.4]
    let now = t < 2.4 ? 0 : t < 4.6 ? 1 : t < 6.8 ? 2 : 3
    Stage {
      StageIsland(layout: l, from: m.from, to: m.to, p: m.p, contentOpacity: fade(m), k: 1.3, side: WingView.side(for: w)) {
        WingView(wing: w, coreWidth: l.core.width, height: l.core.height)
      }
      HStack(spacing: 14) {
        ForEach(Array(["speaker.wave.3.fill", "airpods.pro", "magicmouse.fill", "lock.open.fill"].enumerated()), id: \.offset) { i, sym in
          Keycap(symbol: sym, lit: lit[i]).opacity(now == i ? 1 : 0.35)
        }
      }
      .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 64)
    }
  }
}

struct Keycap: View {
  var symbol: String?
  var text: String?
  var lit = false
  var body: some View {
    Group { if let symbol { Image(systemName: symbol) } else { Text(text ?? "") } }
      .font(.system(size: 17, weight: .semibold)).foregroundStyle(lit ? Brand.onAccent : .white)
      .frame(minWidth: 46, minHeight: 46).padding(.horizontal, text != nil && (text?.count ?? 0) > 1 ? 6 : 0)
      .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(lit ? AnyShapeStyle(Brand.accent) : AnyShapeStyle(Color.black.opacity(0.55))))
      .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.2), lineWidth: 1))
      .offset(y: lit ? 2 : 0)
  }
}

private struct MusicScene: View {
  let t: Double
  static let found = Wing(symbol: "music.note", label: "Golden Hour", value: "Mira Vale", tint: .green, seconds: 3, kind: .music)
  var body: some View {
    let l = stageLayout([.music, .timer])
    let m = morph(t, [(0, .closed), (0.3, .compact), (2.6, .open), (6.6, .compact), (7.2, .wing), (8.8, .compact)])
    let wing = m.to == .wing || (m.from == .wing && m.p < 0.5)
    Stage {
      StageIsland(layout: l, from: m.from, to: m.to, p: m.p, contentOpacity: fade(m), side: wing ? WingView.side(for: Self.found) : IslandLayout.compactWing) {
        if showsOpen(m) {
          OpenView(model: demoIsland(l), app: DemoData.model, actions: Actions(), widgets: [.music, .timer], size: .standard)
        } else if wing {
          WingView(wing: Self.found, coreWidth: l.core.width, height: l.core.height)
        } else {
          CompactContent(model: demoIsland(l, compact: .music), app: DemoData.model)
        }
      }
      Cursor(at: t < 2.4 ? mix(CGPoint(x: 520, y: 230), CGPoint(x: 352, y: 14), smooth(ramp(t, 1.4, 2.3)))
               : mix(CGPoint(x: 352, y: 14), CGPoint(x: 297, y: 92), smooth(ramp(t, 3.4, 4.0))),   // the play button of the compact music card
             pressed: t > 4.3 && t < 4.5, opacity: 1 - ramp(t, 6.2, 6.5))
      if t > 4.8 { Hint(text: "Song recognition: “What's playing?”").opacity(inOut(t, 4.8, 9.2)) }
    }
  }
}

extension CGPoint { static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) } }

private struct ShelfScene: View {
  let t: Double
  var body: some View {
    let l = stageLayout([.shelf, .music])
    let m = morph(t, [(0, .closed), (1.3, .open), (3.3, .closed)])
    // Part 1: drag a file to the notch, drop on "Keep". Part 2: drag another file and shake: a Pocket opens.
    let p1 = mix(CGPoint(x: 130, y: 290), CGPoint(x: 300, y: 80), smooth(ramp(t, 0.3, 1.4)))
    let shake = t > 5.0 && t < 5.9 ? sin((t - 5.0) * 26) * 34 : 0
    let p2 = mix(CGPoint(x: 640, y: 260), CGPoint(x: 540, y: 110), smooth(ramp(t, 4.2, 5.0))) + CGPoint(x: shake, y: 0)
    let pocketIn = ramp(t, 5.9, 6.2), dropIn = t > 6.7, keep = ramp(t, 8.3, 8.6)
    Stage {
      StageIsland(layout: l, from: m.from, to: m.to, p: m.p, contentOpacity: fade(m)) {
        VStack(spacing: 8) {
          TopRow(layout: l, app: DemoData.model, actions: Actions()).frame(height: l.core.height)
          Group {
            if t < 2.0 {
              DropTargets(target: .shelf)
            } else {
              HStack(spacing: IslandSize.gap) {
                WidgetCard(kind: .shelf, app: DemoData.model, actions: Actions()).frame(width: WidgetKind.shelf.width)
                WidgetCard(kind: .music, app: DemoData.model, actions: Actions())
              }
            }
          }
          .frame(height: IslandSize.rowHeight).padding(.horizontal, IslandSize.pad)
        }
        .foregroundStyle(.white)
      }
      if t < 2.0 { FileGhost(name: "Hero shot.heic").position(p1).opacity(1 - ramp(t, 1.8, 2.0)) }
      if t > 4.0 && t < 6.8 { FileGhost(name: "Logo.png").position(p2).opacity(ramp(t, 4.0, 4.2) * (1 - ramp(t, 6.5, 6.8))) }
      if t > 4.9 && t < 5.9 { Text("shake").font(.system(size: 12, weight: .bold)).foregroundStyle(.white).position(x: 540, y: 70).opacity(0.85) }
      PocketView(model: { let pm = PocketModel(); pm.files = dropIn ? [URL(fileURLWithPath: "/Demo/Logo.png")] : []; pm.targeted = t > 6.2 && t < 6.7; return pm }())
        .scaleEffect(0.78 * (0.85 + 0.15 * springy(pocketIn)), anchor: .top)
        .position(x: 540, y: 118 + PocketController.size.height / 2).opacity(pocketIn * (1 - keep))
      Cursor(at: t < 3 ? p1 + CGPoint(x: 12, y: 8) : t < 7.4 ? p2 + CGPoint(x: 12, y: 8) : mix(p2, CGPoint(x: 462, y: 262), smooth(ramp(t, 7.4, 8.2))),
             pressed: t > 8.2 && t < 8.4, opacity: (t < 2.3 || t > 4.0) && t < 9.2 ? 1 : 0)
    }
  }
}

struct FileGhost: View {
  let name: String
  var body: some View {
    VStack(spacing: 2) {
      Image(nsImage: DemoData.fileIcon(URL(fileURLWithPath: "/x/\(name)"))).resizable().frame(width: 46, height: 46)
      Text(name).font(.system(size: 10, weight: .medium)).foregroundStyle(.white).padding(.horizontal, 5).background(Capsule().fill(Color(hex: 0x2F6FE0)))
    }
    .opacity(0.92)
  }
}

private struct ClipScene: View {
  let t: Double
  var body: some View {
    let up = smooth(ramp(t, 1.3, 1.7)) * (1 - smooth(ramp(t, 5.6, 6.0)))
    let links = t > 3.4
    let items = DemoData.model.clips.filtered(query: "", kind: links ? .link : nil)
    let l = stageLayout([.music])
    let m = morph(t, [(0, .closed), (5.6, .wing), (6.9, .closed)])
    Stage(dim: up > 0.5, dock: false) {
      StageIsland(layout: l, from: m.from, to: m.to, p: m.p, contentOpacity: fade(m), k: 1.3, side: WingView.side(for: Wing(symbol: "doc.on.doc.fill", label: "Copied", value: "⌘V"))) {
        WingView(wing: Wing(symbol: "doc.on.doc.fill", label: "Copied", value: "⌘V"), coreWidth: l.core.width, height: l.core.height)
      }
      HStack(spacing: 8) { Keycap(text: "⌃", lit: t > 0.5 && t < 1.4); Keycap(text: "⌥", lit: t > 0.6 && t < 1.4); Keycap(text: "V", lit: t > 0.8 && t < 1.4) }
        .position(x: 350, y: 140).opacity(1 - ramp(t, 1.4, 1.7))
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 6) {
          ForEach(["All", "★", "Text", "Links", "Colours", "Images", "Files"], id: \.self) { c in
            let on = (c == "All" && !links) || (c == "Links" && links)
            Text(c).font(.system(size: 11, weight: .semibold)).padding(.horizontal, 9).frame(height: 22)
              .background(Capsule().fill(on ? AnyShapeStyle(Brand.accent) : AnyShapeStyle(.white.opacity(0.08))))
              .foregroundStyle(on ? Brand.onAccent : .white.opacity(0.85))
          }
          Spacer()
        }
        HStack(spacing: 10) {
          ForEach(items.prefix(5)) { c in ClipCard(item: c).scaleEffect(0.7, anchor: .topLeading).frame(width: 147, height: 168, alignment: .topLeading) }
        }
      }
      .padding(14)
      .frame(width: 680, height: 220, alignment: .topLeading)
      .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.black.opacity(0.92)))
      .position(x: 350, y: 340 - 116 + (1 - up) * 240)
      Cursor(at: t < 3.4 ? CGPoint(x: 600, y: 300) : mix(CGPoint(x: 240, y: 160), CGPoint(x: 110, y: 250), smooth(ramp(t, 3.9, 4.8))),
             pressed: (t > 3.3 && t < 3.45) || (t > 5.0 && t < 5.2), opacity: up)
    }
  }
}

private struct LiveScene: View {
  let t: Double
  /// The demo's second activity and the mic in use (a model of its own, so the shared demo model stays as it is).
  static let app: AppModel = {
    let m = DemoData.model, a = AppModel()
    a.events = m.events; a.selectedDay = m.selectedDay; a.clock = m.clock; a.calendarAccess = .allowed
    a.stopwatch.start(now: Date().addingTimeInterval(-754)); a.tick = Date()
    a.capture = CaptureState(mic: true, app: "FaceTime")
    return a
  }()
  var body: some View {
    let l = stageLayout([.calendar, .timer]), app = Self.app
    let m = morph(t, [(0, .closed), (0.3, .compact), (4.4, .open), (7.0, .compact)])
    let kind: AppModel.Compact = t < 7.2 ? .calendar : .capture
    let bubbleIn = t < 7.2 ? springProgress(t - 2.0, Motion.bubble) * (m.to == .compact ? 1 : 0) : 0
    let side = CompactContent.side(for: kind, app: app)
    Stage {
      StageIsland(layout: l, from: m.from, to: m.to, p: m.p, contentOpacity: fade(m), side: side) {
        if showsOpen(m) {
          OpenView(model: demoIsland(l, app: app), app: app, actions: Actions(), widgets: [.calendar, .timer], size: .standard)
        } else {
          CompactContent(model: demoIsland(l, compact: kind, app: app), app: app).id(kind)
        }
      }
      // The second activity buds off the pill's right end into a small round bubble.
      let pill = l.compactShape(side: side).width * stageK, d = l.core.height * stageK
      Circle().fill(.black).frame(width: d, height: d)
        .overlay(LiveGlyph(kind: .stopwatch, app: app).scaleEffect(stageK).foregroundStyle(.white).opacity(ramp(bubbleIn, 0.6, 1)))
        .position(x: 350 + pill / 2 - d / 2 + (7 * stageK + d) * bubbleIn, y: d / 2)
        .opacity(bubbleIn > 0.01 ? 1 : 0)
      Hint(text: t < 2.0 ? "Next: Design review at 10:30" : t < 4.4 ? "A stopwatch buds off into a bubble" : t < 7.0 ? "Open: your day, timer and stopwatch" : "FaceTime is using the mic")
    }
  }
}

private struct NotesScene: View {
  let t: Double
  static let sent = Wing(symbol: "note.text", label: "Apple Notes", value: "Sent", tint: .green)
  var body: some View {
    let l = stageLayout([.notes, .mirror])
    let m = morph(t, [(0, .closed), (0.5, .open), (5.0, .wing), (7.0, .closed)])
    let wing = m.to == .wing || (m.from == .wing && m.to == .closed)
    Stage {
      StageIsland(layout: l, from: m.from, to: m.to, p: m.p, contentOpacity: fade(m), k: wing ? 1.3 : stageK, side: wing ? WingView.side(for: Self.sent) : nil) {
        if wing { WingView(wing: Self.sent, coreWidth: l.core.width, height: l.core.height) }
        else { OpenView(model: demoIsland(l), app: DemoData.model, actions: Actions(), widgets: [.notes, .mirror], size: .standard) }
      }
      Cursor(at: mix(CGPoint(x: 520, y: 250), CGPoint(x: 250, y: 110), smooth(ramp(t, 1.0, 2.2))), pressed: t > 4.4 && t < 4.6, opacity: inOut(t, 0.8, 4.9))
      Hint(text: t < 2.6 ? "Several quick notes" : t < 4.4 ? "A camera mirror, only when you open it" : "Send a note to Apple Notes")
    }
  }
}

private struct AgentsScene: View {
  let t: Double
  var body: some View {
    let c = t, t = max(0, t - 1.6)   // first 1.6 s: the one-click Connect, then the agent at work
    let l = stageLayout([.agents])
    let approved = t > 5.7, m = morph(t, [(0, .closed), (0.4, .compact), (2.2, .wing), (3.6, .open), (7.4, .compact), (8.4, .wing), (9.5, .closed)])
    let app = approved ? DemoData.agentsApproved : DemoData.model
    let ask = Wing(symbol: "sparkle", label: "website", value: "Approve?", tint: .orange)
    let done = Wing(symbol: "chevron.left.forwardslash.chevron.right", label: "api", value: "Done", tint: .green)
    let wing = t < 6 ? ask : done
    let compactSide = CompactContent.side(for: .agent, app: app)
    Stage {
      StageIsland(layout: l, from: m.from, to: m.to, p: m.p, contentOpacity: fade(m),
                  side: m.to == .wing || m.from == .wing ? WingView.side(for: wing) : compactSide) {
        if m.to == .open || (m.from == .open && m.to != .wing) && m.p < 0.5 {
          OpenView(model: demoIsland(l), app: app, actions: Actions(), widgets: [.agents], size: .standard)
        } else if m.to == .wing || (m.from == .wing && m.p < 0.5) {
          WingView(wing: wing, coreWidth: l.core.width, height: l.core.height)
        } else {
          CompactContent(model: demoIsland(l, compact: .agent, app: app), app: app)
        }
      }
      Cursor(at: t < 3.4 ? mix(CGPoint(x: 560, y: 260), CGPoint(x: 352, y: 14), smooth(ramp(t, 2.4, 3.3)))
               : mix(CGPoint(x: 352, y: 14), CGPoint(x: 186, y: 90), smooth(ramp(t, 4.2, 5.2))),
             pressed: t > 5.4 && t < 5.7, opacity: inOut(t, 2.3, 7.2))
      ConnectCard(connected: c > 1.0).opacity(inOut(c, 0, 1.9)).frame(maxHeight: .infinity).offset(y: 30)
      Cursor(at: mix(CGPoint(x: 560, y: 300), CGPoint(x: 432, y: 200), smooth(ramp(c, 0.1, 0.7))), pressed: c > 0.8 && c < 1.0, opacity: inOut(c, 0, 1.7))
      Hint(text: c < 1.6 ? "Settings › AI Agents › Connect" : t < 2.2 ? "Claude Code is editing" : t < 3.6 ? "It asks before running a command" : t < 7.4 ? "Approve from the island" : "Done: a nudge at the notch")
    }
  }
}

/// Settings › AI Agents' Connect row in miniature (one click; Notchpod adds its hooks itself).
private struct ConnectCard: View {
  let connected: Bool
  var body: some View {
    HStack(spacing: 12) {
      AgentGlyph(agent: DemoData.agent, state: .working, size: 22)
      VStack(alignment: .leading, spacing: 2) {
        Text(DemoData.agent.title).font(.system(size: 13, weight: .semibold))
        Text(connected ? "Connected" : "Not connected").font(.system(size: 11)).foregroundStyle(connected ? .green : .white.opacity(0.6))
      }
      Spacer(minLength: 20)
      Text(connected ? "Disconnect" : "Connect…").font(.system(size: 12, weight: .semibold)).padding(.horizontal, 12).frame(height: 26)
        .background(Capsule().fill(connected ? AnyShapeStyle(.white.opacity(0.12)) : AnyShapeStyle(Brand.accent)))
        .foregroundStyle(connected ? .white : Brand.onAccent)
    }
    .foregroundStyle(.white).padding(.horizontal, 16).frame(width: 320, height: 62)
    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.black.opacity(0.75)))
  }
}

private struct LookScene: View {
  let t: Double
  var body: some View {
    let l = stageLayout([.music, .calendar])
    let glass = (t > 2.2 && t < 4.4)
    let accents: [Accent] = [.champagne, .sky, .pink, .orange]
    let ai = min(3, Int(ramp(t, 4.6, 6.8) * 4))
    let order: [WidgetKind] = t < 7.4 ? [.music, .calendar, .timer] : [.timer, .music, .calendar]
    let screens = ramp(t, 9.0, 9.4) * (1 - ramp(t, 11.0, 11.4))
    Stage {
      StageIsland(layout: l, to: .open, p: 1, glass: glass) {
        OpenView(model: demoIsland(l), app: DemoData.model, actions: Actions(), widgets: [.music, .calendar], size: .standard)
      }
      VStack(spacing: 14) {
        HStack(spacing: 10) {
          ForEach(["Black", "Glass"], id: \.self) { s in
            Text(s).font(.system(size: 12, weight: .semibold)).padding(.horizontal, 14).frame(height: 28)
              .background(Capsule().fill((s == "Glass") == glass ? AnyShapeStyle(.white) : AnyShapeStyle(.black.opacity(0.5))))
              .foregroundStyle((s == "Glass") == glass ? .black : .white)
          }
          Divider().frame(height: 20).overlay(.white.opacity(0.3))
          ForEach(Array(accents.enumerated()), id: \.offset) { i, a in
            Circle().fill(Color(hex: a.hex)).frame(width: 20, height: 20)
              .overlay(Circle().strokeBorder(.white, lineWidth: 2).padding(-4).opacity(i == ai ? 1 : 0))
          }
          Divider().frame(height: 20).overlay(.white.opacity(0.3))
          HStack(spacing: 6) {
            ForEach(order) { w in
              Image(systemName: w.symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(hex: accents[ai].hex))
                .frame(width: 34, height: 28).background(RoundedRectangle(cornerRadius: 8).fill(.black.opacity(0.7)))
            }
          }
          .animation(.spring(duration: 0.4, bounce: 0.2), value: order)
        }
        .padding(10).background(Capsule().fill(.black.opacity(0.35)))
        .opacity(1 - screens)
        .overlay {
          HStack(spacing: 8) {
            ForEach(Array([("laptopcomputer", "Built-in · Show"), ("display", "External · On hover"), ("arrow.up.left.and.arrow.down.right", "Full screen · Quiet")].enumerated()), id: \.offset) { _, c in
              Label(c.1, systemImage: c.0).font(.system(size: 12, weight: .semibold)).padding(.horizontal, 12).frame(height: 30)
                .background(Capsule().fill(.black.opacity(0.6))).foregroundStyle(.white)
            }
          }
          .opacity(screens)
        }
      }
      .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 58)
    }
  }
}

private struct PrivacyScene: View {
  let t: Double
  let app: AppDelegate?
  var body: some View {
    Stage(dim: true) {
      HStack(spacing: 28) {
        ZStack {
          RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.black.opacity(0.65)).frame(width: 220, height: 150)
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.25), lineWidth: 1))
          IslandShape(top: 4, bottom: 9).fill(.black).frame(width: 60, height: 14).offset(y: -68)
          ForEach(0..<4, id: \.self) { i in
            let a = t * 1.05 + Double(i) * .pi / 2
            Image(systemName: ["calendar", "doc.on.clipboard.fill", "music.note", "tray.full.fill"][i])
              .font(.system(size: 16, weight: .semibold)).foregroundStyle(Brand.accent)
              .offset(x: cos(a) * 62, y: sin(a) * 34 + 6)
          }
          Image(systemName: "lock.fill").font(.system(size: 22, weight: .bold)).foregroundStyle(.white).offset(y: 6)
          Capsule().fill(.white.opacity(0.25)).frame(width: 250, height: 8).offset(y: 80)
        }
        ZStack {
          Image(systemName: "cloud.fill").font(.system(size: 60)).foregroundStyle(.white.opacity(0.35))
          Image(systemName: "line.diagonal").font(.system(size: 70, weight: .bold)).foregroundStyle(.red.opacity(0.85))
            .scaleEffect(0.9 + 0.1 * sin(t * 2.1))
        }
        .frame(width: 120)
      }
      .offset(y: 20)
      HStack(spacing: 4) {
        ForEach(0..<6, id: \.self) { i in Circle().fill(.white.opacity(0.6)).frame(width: 5, height: 5).opacity(0.3 + 0.7 * abs(sin(t * 3 - Double(i) * 0.5))) }
      }
      .offset(x: 75, y: 190)
    }
    .overlay(alignment: .bottom) { if let app { PermissionRows(app: app).padding(.bottom, 58) } }
  }
}

/// The permissions page's switches: each turns its feature on, which is when macOS asks.
struct PermissionRows: View {
  let app: AppDelegate
  @Bindable var prefs = Prefs.shared
  var body: some View {
    HStack(spacing: 8) {
      chip("calendar", "Calendar", $prefs.calendarOn)
      chip("doc.on.clipboard", "Clipboard", $prefs.clipboardOn)
      chip("airpods", "Bluetooth", Binding(get: { prefs.wingOn(.bluetooth) }, set: { prefs.wings[.bluetooth] = $0 }))
    }
  }
  private func chip(_ s: String, _ t: String, _ on: Binding<Bool>) -> some View {
    Toggle(isOn: on) { Label(t, systemImage: s).font(.system(size: 12, weight: .semibold)) }
      .toggleStyle(.button).buttonStyle(.plain)
      .padding(.horizontal, 12).frame(height: 30)
      .background(Capsule().fill(on.wrappedValue ? AnyShapeStyle(Brand.accent) : AnyShapeStyle(.black.opacity(0.55))))
      .foregroundStyle(on.wrappedValue ? Brand.onAccent : .white)
      .help("Turn on \(t). macOS asks for access now, not before.")
  }
}

private struct DoneScene: View {
  let t: Double
  var body: some View {
    let l = stageLayout([.music])
    let m = morph(t, [(0, .closed), (0.6, .wing), (2.8, .closed), (3.6, .peek), (4.0, .closed)])
    Stage {
      StageIsland(layout: l, from: m.from, to: m.to, p: m.p, contentOpacity: fade(m), k: 1.3,
                  side: WingView.side(for: Wing(symbol: "checkmark.circle.fill", label: "Ready", value: "Notchpod", tint: .green))) {
        WingView(wing: Wing(symbol: "checkmark.circle.fill", label: "Ready", value: "Notchpod", tint: .green), coreWidth: l.core.width, height: l.core.height)
      }
      Cursor(at: mix(CGPoint(x: 470, y: 230), CGPoint(x: 352, y: 16), smooth(ramp(t, 2.8, 3.6))), opacity: 1 - ramp(t, 4.6, 5.2))
      PodMark(progress: ramp(t, 0.8, 1.8)).frame(width: 120).position(x: 350, y: 210)
    }
  }
}
