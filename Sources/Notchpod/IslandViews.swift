import AppKit
import AVKit
import NotchpodCore
import SwiftUI

/// Everything a view inside the island (or a preview of it) can ask the app to do.
@MainActor final class Actions {
  var playPause: () -> Void = {}
  var next: () -> Void = {}
  var previous: () -> Void = {}
  var openPlayer: () -> Void = {}
  var seek: (Double) -> Void = { _ in }   // seconds into the song
  var settings: (SettingsPage?) -> Void = { _ in }
  var timerStart: (Double) -> Void = { _ in }
  var timerToggle: () -> Void = {}
  var timerAdd: () -> Void = {}
  var timerCancel: () -> Void = {}
  var stopwatchToggle: () -> Void = {}
  var stopwatchReset: () -> Void = {}
  var copyText: (String) -> Void = { _ in }   // the calculator's Copy
  var recognize: () -> Void = {}
  var shelfRemove: (ShelfFile) -> Void = { _ in }
  var shelfClear: () -> Void = {}
  var shelfAirDrop: ([URL]) -> Void = { _ in }
  var shelfReveal: (URL) -> Void = { _ in }
  var shelfOpen: (URL) -> Void = { _ in }
  var convert: ([URL], ConvertFormat) -> Void = { _, _ in }
  var copyClip: (ClipItem) -> Void = { _ in }
  var pinClip: (ClipItem) -> Void = { _ in }
  var deleteClip: (ClipItem) -> Void = { _ in }
  var showClipboard: () -> Void = {}
  var enableClipboard: () -> Void = {}
  var enableCalendar: () -> Void = {}
  var openCalendarApp: () -> Void = {}
  // Agents
  var agentAnswer: (AgentSession, Bool?) -> Void = { _, _ in }   // true approve, false deny, nil terminal
  var agentDismiss: (AgentSession) -> Void = { _ in }
  var agentMute: (String) -> Void = { _ in }
  var agentClear: () -> Void = {}
  var enableDownloads: () -> Void = {}
  var notesChanged: (String) -> Void = { _ in }
  var noteEdit: ((inout NotesStore) -> Void) -> Void = { _ in }   // flip, add, select (saved by the app)
  var noteDelete: (UUID) -> Void = { _ in }
  var noteUndo: () -> Void = {}
  var noteShare: ([Note]) -> Void = { _ in }
  var notesClosed: () -> Void = {}
  var enableMirror: () -> Void = {}
  var quit: () -> Void = { NSApp.terminate(nil) }
}

// MARK: Open island

struct OpenView: View {
  let model: IslandModel
  let app: AppModel
  let actions: Actions
  var widgets: [WidgetKind]?     // demos: a fixed set instead of the user's layout
  var size: IslandSize?
  var prefs = Prefs.shared

  var body: some View {
    let l = model.layout, sz = size ?? prefs.size, layout = WidgetLayout(widgets ?? prefs.layout.widgets)
    let width = l.shape(.open).width
    // Cards sit at the frames NotchpodCore computes for this island's width (tested: they fill it with equal
    // padding and never overlap), each clipped to its own shape.
    let frames = sz.cardFrames(for: layout, notchHeight: l.core.height, islandWidth: width)
    VStack(spacing: 0) {
      TopRow(layout: l, app: app, actions: actions, now: Date())   // re-evaluated on every open: the date stays current
        .frame(height: l.core.height)
      ZStack(alignment: .topLeading) {
        ForEach(Array(zip(layout.widgets, frames)), id: \.0) { w, f in
          WidgetCard(kind: w, app: app, actions: actions, solo: layout.widgets.count == 1)
            .frame(width: f.width, height: f.height)
            .offset(x: f.minX)
        }
        .opacity(app.dragActive ? 0.15 : 1)
        if app.dragActive { DropTargets(target: app.dropTarget).padding(.horizontal, IslandSize.pad + IslandSize.ear).frame(height: frames.first?.height ?? 0) }
      }
      .frame(width: width, height: frames.first?.height ?? 0, alignment: .topLeading)
      .padding(.top, IslandSize.topGap)
    }
    .frame(width: width, alignment: .top)
    .foregroundStyle(Brand.islandText)
    .environment(\.colorScheme, .dark)
    .environment(\.islandOpen, model.contentOpen)
  }
}

extension EnvironmentValues {
  /// The open island is on screen. Clocks (timer ring, song progress) and bars run only then.
  @Entry var islandOpen = true
}

/// The notch row: date on the left of the camera, battery and Settings on the right. Nothing over the notch itself.
struct TopRow: View {
  let layout: IslandLayout
  let app: AppModel
  let actions: Actions
  var now = Date()
  var body: some View {
    HStack(spacing: 0) {
      HStack(spacing: 6) {
        GlyphMark().fill(Brand.islandSecondary).frame(width: 15, height: 15)
        Text(now, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
          .font(.system(size: 12, weight: .semibold)).foregroundStyle(Brand.islandSecondary)
          .lineLimit(1).minimumScaleFactor(0.8)
      }
      .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 22)
      Color.clear.frame(width: layout.hasNotch ? layout.core.width + 12 : 0)
      HStack(spacing: 10) {
        if let p = app.power {
          Label {
            Text("\(p.percent) %").font(.system(size: 12, weight: .semibold).monospacedDigit())
          } icon: {
            Image(systemName: p.onAC ? "battery.100percent.bolt" : p.percent <= 20 ? "battery.25percent" : "battery.75percent")
              .foregroundStyle(p.percent <= 20 && !p.onAC ? .orange : p.onAC ? .green : .white)
          }
          .labelStyle(.titleAndIcon).foregroundStyle(Brand.islandSecondary)
          .accessibilityLabel("Battery \(p.percent) percent\(p.onAC ? ", charging" : "")")
        }
        IslandIconButton(symbol: "gearshape.fill", size: 22, label: "Settings") { actions.settings(nil) }
      }
      .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 18)
    }
  }
}

struct DropTargets: View {
  let target: AppModel.DropTarget?
  var body: some View {
    HStack(spacing: 10) {
      zone("tray.and.arrow.down.fill", "Keep on the Shelf", on: target == .shelf).frame(maxWidth: .infinity)
      zone("airplayaudio", "AirDrop", on: target == .airdrop, symbol2: "wifi").frame(width: 150)
    }
  }
  private func zone(_ s: String, _ t: String, on: Bool, symbol2: String? = nil) -> some View {
    VStack(spacing: 8) {
      Image(systemName: s == "airplayaudio" ? "dot.radiowaves.left.and.right" : s).font(.system(size: 24, weight: .semibold))
      Text(t).font(.system(size: 13, weight: .semibold))
    }
    .foregroundStyle(on ? Brand.accent : .white.opacity(0.7))
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(on ? Brand.accent.opacity(0.12) : .white.opacity(0.05)))
    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
      .strokeBorder(on ? Brand.accent : .white.opacity(0.25), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
  }
}

struct WidgetCard: View {
  let kind: WidgetKind
  let app: AppModel
  let actions: Actions
  var solo = false
  @Environment(\.islandGlass) private var glassOverride
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: IslandSize.cardRadius, style: .continuous)
    let glass = glassOverride ?? (Prefs.shared.look == .glass && !reduceTransparency)
    Group {
      switch kind {
      case .music: MusicWidget(app: app, actions: actions, solo: solo)
      case .shelf: ShelfWidget(app: app, actions: actions)
      case .calendar: CalendarWidget(app: app, actions: actions, solo: solo)
      case .timer: TimerWidget(app: app, actions: actions)
      case .clipboard: ClipboardWidget(app: app, actions: actions)
      case .agents: AgentsWidget(app: app, actions: actions, solo: solo)
      case .downloads: DownloadsWidget(app: app, actions: actions)
      case .notes: NotesWidget(app: app, actions: actions)
      case .mirror: MirrorWidget(app: app, actions: actions)
      case .calculator: CalculatorWidget(app: app, actions: actions)
      }
    }
    .padding(kind == .mirror && Prefs.shared.mirrorOn ? 6 : 12)
    // min 0: content can never make a card bigger than its frame (it would grow out of the row, centred)
    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
    .background(shape.fill(glass ? Color.white.opacity(0.10) : Brand.islandCard))
    .probeFrame("card-\(kind.rawValue)")
    .overlay(shape.strokeBorder(.white.opacity(glass ? 0.12 : 0.05), lineWidth: 0.5))   // a hairline edge: depth
    .clipShape(shape)   // nothing runs under a neighbour
  }
}

extension EnvironmentValues {
  /// The island uses the Glass look: cards get a lighter fill over the blurred wallpaper.
  @Entry var islandGlass: Bool? = nil   // previews force it; the live island follows Settings
}

// MARK: Music

struct Artwork: View {
  let image: NSImage?
  var size: CGFloat = 56
  var body: some View {
    Group {
      if let image {
        Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
      } else {
        ZStack {
          LinearGradient(colors: [Color(hex: 0x3B3F4A), Color(hex: 0x1C1E24)], startPoint: .topLeading, endPoint: .bottomTrailing)
          Image(systemName: "music.note").font(.system(size: size * 0.38, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
        }
      }
    }
    .frame(width: size, height: size)
    .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
    .accessibilityHidden(true)
  }
}

/// The big artwork: a soft glow in its own colour behind it, the source app's icon as a badge, and a cross-fade
/// when the song changes (animated only on change).
struct ArtworkTile: View {
  let app: AppModel
  var size: CGFloat
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var body: some View {
    let key = "\(app.nowPlaying?.title ?? "")|\(app.artwork == nil)"
    let hover = app.artworkHover   // 0…1 across the artwork while the pointer is over it, else nil
    ZStack(alignment: .bottomTrailing) {
      Artwork(image: app.artwork ?? app.themeArtwork, size: size)
        .id(key)
        .transition(reduceMotion ? AnyTransition.opacity : AnyTransition(.blurReplace))   // the old song blurs out, the new one sharpens in
        // Atoll-style 3D tilt toward the pointer with a soft highlight where it is; springs back when it leaves.
        .overlay {
          if let hover {
            RadialGradient(colors: [.white.opacity(0.28), .clear], center: UnitPoint(x: hover.x, y: hover.y), startRadius: 0, endRadius: size * 0.75)
              .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)).allowsHitTesting(false)
          }
        }
        .rotation3DEffect(.degrees(hover.map { ($0.y - 0.5) * -16 } ?? 0), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
        .rotation3DEffect(.degrees(hover.map { ($0.x - 0.5) * 16 } ?? 0), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
        .scaleEffect(hover == nil ? 1 : 1.03)
        .animation(.spring(duration: 0.35, bounce: 0.25), value: hover)
        .onContinuousHover { phase in   // pointer moves only: nothing runs while the pointer is still or away
          switch phase {
          case .active(let p): app.artworkHover = CGPoint(x: min(1, max(0, p.x / size)), y: min(1, max(0, p.y / size)))
          case .ended: app.artworkHover = nil
          }
        }
        .shadow(color: app.tint.opacity(0.55), radius: size * 0.16, y: size * 0.04)
      if let icon = app.sourceIcon {
        Image(nsImage: icon).resizable().frame(width: size * 0.3, height: size * 0.3)
          .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
          .offset(x: size * 0.07, y: size * 0.07)
      }
    }
    .frame(width: size, height: size)
    .animation(.smooth(duration: 0.35), value: key)
  }
}

struct MusicWidget: View {
  let app: AppModel
  let actions: Actions
  var solo = false
  var body: some View {
    let np = app.nowPlaying
    HStack(alignment: .center, spacing: solo ? 16 : 10) {
      ArtworkTile(app: app, size: solo ? 100 : 64)
        .onTapGesture { actions.openPlayer() }
      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text(np?.title.nonEmpty ?? "Nothing playing").font(.system(size: solo ? 16 : 14, weight: .bold)).lineLimit(1)
          if Prefs.shared.songRecognition {
            Spacer(minLength: 0)
            Button(action: actions.recognize) {
              Image(systemName: "waveform.badge.magnifyingglass").font(.system(size: 13, weight: .semibold)).frame(width: 22, height: 20)
            }
            .buttonStyle(.plain).foregroundStyle(Brand.islandSecondary).help("What's playing?").accessibilityLabel("What's playing? Recognize a song")
            .disabled(app.recognition == .listening)
          }
          if solo && app.player != nil {   // in a row of cards the app icon on the artwork says it
            Text(app.sourceName).font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
              .padding(.horizontal, 5).frame(height: 15).background(Capsule().fill(.white.opacity(0.12)))
              .fixedSize()
          }
        }
        if app.recognition != .idle {
          RecognitionLine(state: app.recognition).padding(.top, 2)
        } else {
          Text(np.map { $0.artist.nonEmpty ?? ($0.playing ? "Playing" : "Paused") } ?? "Play something in Music, Spotify or a browser")
            .font(.system(size: solo ? 13 : 12, weight: .semibold)).foregroundStyle(np == nil ? Brand.islandSecondary : app.tint)
            .lineLimit(1).padding(.top, 2)
        }
        Spacer(minLength: 6)
        Progress(app: app, times: solo, seek: actions.seek)
        Spacer(minLength: 6)
        controls
      }
    }
    .frame(maxHeight: .infinity)
  }

  @ViewBuilder private var controls: some View {
    if app.player == .other && !app.hasControls {
      // App Store build, browser tab: macOS gives no way to press play there without extra permissions.
      Button { actions.openPlayer() } label: {
        Label("Show in \(app.sourceName.components(separatedBy: " · ").last ?? "browser")", systemImage: "arrow.up.forward.app")
          .font(.system(size: 11, weight: .semibold)).padding(.horizontal, 10).frame(height: 26)
          .background(Capsule().fill(.white.opacity(0.1)))
      }
      .buttonStyle(PressStyle())
    } else {
      HStack(spacing: 0) {
        if solo { IslandIconButton(symbol: "list.bullet", size: 30, label: "Open the player", plain: true, action: actions.openPlayer); Spacer(minLength: 2) }
        IslandIconButton(symbol: "backward.fill", size: 30, label: "Previous", plain: true, action: actions.previous)
        Spacer(minLength: 2)
        IslandIconButton(symbol: app.isPlaying ? "pause.fill" : "play.fill", size: 38, label: app.isPlaying ? "Pause" : "Play", action: actions.playPause)
        Spacer(minLength: 2)
        IslandIconButton(symbol: "forward.fill", size: 30, label: "Next", plain: true, action: actions.next)
        Spacer(minLength: 2)
        OutputButton()
      }
      .disabled(app.musicControl == .unavailable || app.player == nil)
      .opacity(app.musicControl == .unavailable || app.player == nil ? 0.4 : 1)
    }
  }
}

/// Picks the audio output (AirPlay, AirPods, the Mac's speakers): the system route picker, no permission needed.
/// Song recognition under the title: a live "Listening…", the song found (opens it in Apple Music), or why not.
struct RecognitionLine: View {
  let state: SongRecognition
  var body: some View {
    Group {
      switch state {
      case .idle: EmptyView()
      case .listening:
        Label("Listening…", systemImage: "waveform").symbolEffect(.variableColor.iterative, isActive: true)
          .foregroundStyle(Brand.accent)
      case .found(let title, let artist, let link):
        Button { if let link { NSWorkspace.shared.open(link) } } label: {
          Label(artist.isEmpty ? title : "\(title) · \(artist)", systemImage: link == nil ? "music.note" : "arrow.up.forward.app")
        }
        .buttonStyle(.plain).foregroundStyle(Brand.accent).help(link == nil ? "" : "Open in Apple Music").disabled(link == nil)
      case .failed(let why): Text(why).foregroundStyle(Brand.islandSecondary).help(why)
      }
    }
    .font(.system(size: 12, weight: .semibold)).lineLimit(1)
  }
}

struct OutputButton: View {
  @Environment(\.demoClock) private var demo
  var body: some View {
    Group {
      if demo != nil { Image(systemName: "airplay.audio").font(.system(size: 14, weight: .semibold)).frame(width: 30, height: 30) }
      else { RoutePicker().frame(width: 30, height: 30) }
    }
    .help("Output device")
    .accessibilityLabel("Output device")
  }
}

struct RoutePicker: NSViewRepresentable {
  func makeNSView(context: Context) -> AVRoutePickerView {
    let v = AVRoutePickerView()
    v.isRoutePickerButtonBordered = false
    v.setRoutePickerButtonColor(.white, for: .normal)
    v.setRoutePickerButtonColor(.white, for: .normalHighlighted)
    return v
  }
  func updateNSView(_ v: AVRoutePickerView, context: Context) {}
}

extension AppModel {
  /// A festive theme's colour, else the artwork's colour, or the accent when there is no artwork.
  var tint: Color { (themeAccent ?? artworkTint).map { Color(nsColor: $0) } ?? Brand.accent }
  var sourceIcon: NSImage? {
    guard let id = sourceBundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
    return NSWorkspace.shared.icon(forFile: url.path)
  }
}

/// A light, saturated colour from the artwork for text and bars on black (Atoll / NotchNook "coloured" style).
enum ArtworkTint {
  /// Three colours across the artwork (left, middle, right of a 3 × 3 downsample), lifted so they glow: the album's
  /// palette for the Aurora and Dot glyph themes. Once per track.
  static func palette(_ image: NSImage) -> [CGColor]? {
    guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
    var px = [UInt8](repeating: 0, count: 3 * 3 * 4)
    guard let ctx = CGContext(data: &px, width: 3, height: 3, bitsPerComponent: 8, bytesPerRow: 12, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.interpolationQuality = .medium
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 3, height: 3))
    return (0..<3).map { col in
      var r = 0.0, g = 0.0, b = 0.0
      for row in 0..<3 { let i = (row * 3 + col) * 4; r += Double(px[i]); g += Double(px[i + 1]); b += Double(px[i + 2]) }
      let c = NSColor(srgbRed: r / 765, green: g / 765, blue: b / 765, alpha: 1)
      return NSColor(hue: c.hueComponent, saturation: min(max(c.saturationComponent, 0.45), 0.85), brightness: max(c.brightnessComponent, 0.9), alpha: 1).cgColor
    }
  }

  static func from(_ image: NSImage) -> NSColor? {
    guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
    // Average of a 6×6 downsample, ignoring near-grey cells so a white border doesn't wash the colour out.
    let n = 6
    var px = [UInt8](repeating: 0, count: n * n * 4)
    guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.interpolationQuality = .medium
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
    var best: (sat: CGFloat, color: NSColor)?
    var sum = (r: 0.0, g: 0.0, b: 0.0, k: 0.0)
    for i in stride(from: 0, to: px.count, by: 4) {
      let c = NSColor(srgbRed: CGFloat(px[i]) / 255, green: CGFloat(px[i + 1]) / 255, blue: CGFloat(px[i + 2]) / 255, alpha: 1)
      let s = c.saturationComponent * c.brightnessComponent
      if s > 0.15 { sum.r += Double(c.redComponent); sum.g += Double(c.greenComponent); sum.b += Double(c.blueComponent); sum.k += 1 }
      if best == nil || s > best!.sat { best = (s, c) }
    }
    let base = sum.k > 0 ? NSColor(srgbRed: sum.r / sum.k, green: sum.g / sum.k, blue: sum.b / sum.k, alpha: 1) : best?.color ?? .white
    let h = base.hueComponent, sat = base.saturationComponent
    guard sat > 0.08 else { return NSColor(white: 0.85, alpha: 1) }   // a grey cover: light grey text
    return NSColor(hue: h, saturation: min(max(sat, 0.45), 0.75), brightness: 0.95, alpha: 1)
  }
}

/// The progress line (and, in the full player, elapsed / remaining). Driven by the system clock
/// (`ProgressView(timerInterval:)`) or a 1 s timeline only while the island is open and playing. Streams: "LIVE".
/// Where the source can seek (`AppModel.canSeek`), hover grows the line, a drag shows a thumb and a time bubble,
/// release (or a click) jumps there. Nothing runs at rest: hover enter/exit and drag events only.
struct Progress: View {
  let app: AppModel
  var times = false
  var seek: (Double) -> Void = { _ in }
  @Environment(\.islandOpen) private var open
  @Environment(\.demoClock) private var demo
  @State private var noteShown = false
  var body: some View {
    HStack(spacing: 6) {
      line
      if app.player != nil && !app.canSeek {   // App Store build: browser tab (or Spotify) — say why it can't seek
        Image(systemName: "info.circle").font(.system(size: 10, weight: .semibold)).foregroundStyle(Brand.islandSecondary)
          .onHover { noteShown = $0 }
          .accessibilityLabel(app.seekNote)
      }
    }
    .overlay(alignment: .bottom) {
      if noteShown {
        Text(app.seekNote).font(.system(size: 10, weight: .medium)).foregroundStyle(.white).lineLimit(2)
          .padding(.horizontal, 8).padding(.vertical, 4).background(Capsule().fill(.black.opacity(0.85)))
          .offset(y: -16).allowsHitTesting(false).transition(.opacity)
      }
    }
    .animation(.easeOut(duration: 0.15), value: noteShown)
  }
  @ViewBuilder private var line: some View {
    if let d = app.duration, d > 0, let p = app.positionAt {
      if let demo {
        bar(min(1, (p.position + demo) / d), elapsed: p.position + demo, total: d)
      } else if app.isPlaying && open {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in   // energy-ok: only while the open island shows a playing song
          let e = ctx.date.timeIntervalSince(p.date) + p.position
          bar(min(1, e / d), elapsed: e, total: d)
        }
      } else {
        let e = app.isPlaying ? Date().timeIntervalSince(p.date) + p.position : p.position
        bar(min(1, e / d), elapsed: e, total: d)
      }
    } else if app.isPlaying {
      Text("LIVE").font(.system(size: 9, weight: .heavy)).kerning(2).foregroundStyle(.white.opacity(0.8))
        .frame(maxWidth: .infinity).frame(height: 14).background(Capsule().fill(.white.opacity(0.1)))
    } else {
      Capsule().fill(.white.opacity(0.12)).frame(height: 4)
    }
  }
  private func bar(_ x: Double, elapsed: Double, total: Double) -> some View {
    let seekable = app.canSeek
    let f = min(1, max(0, app.scrub ?? x))
    let big = seekable && (app.seekHover || app.scrub != nil)
    let shown = app.scrub.map { $0 * total } ?? elapsed
    return VStack(spacing: 3) {
      GeometryReader { g in
        let w = max(1, g.size.width)
        ZStack(alignment: .leading) {
          Capsule().fill(.white.opacity(big ? 0.22 : 0.15))
          Capsule().fill(app.tint).frame(width: max(big ? 6 : 4, w * f))
        }
        .frame(height: big ? 6 : 4)
        .overlay(alignment: .leading) {   // the thumb springs in on hover / drag
          Circle().fill(.white).frame(width: 11, height: 11).shadow(color: .black.opacity(0.4), radius: 2)
            .scaleEffect(big ? (app.scrub != nil ? 1.15 : 1) : 0.01).opacity(big ? 1 : 0)
            .offset(x: w * f - 5.5)
        }
        .overlay {   // the time bubble above the thumb while dragging
          if let s = app.scrub {
            Text(CountdownTimer.format(s * total)).font(.system(size: 10, weight: .bold).monospacedDigit()).foregroundStyle(.black)
              .padding(.horizontal, 6).frame(height: 17).background(Capsule().fill(.white))
              .fixedSize().position(x: min(max(w * s, 18), w - 18), y: -12).allowsHitTesting(false)
              .transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .bottom)))
          }
        }
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { h in if seekable { app.seekHover = h } }
        .gesture(DragGesture(minimumDistance: 0)
          .onChanged { v in app.scrub = min(1, max(0, v.location.x / w)) }
          .onEnded { v in
            let to = min(1, max(0, v.location.x / w)) * total
            seek(to)          // sets the new position first (optimistic), so the line never jumps back
            app.scrub = nil
          }, including: seekable ? .all : .subviews)
      }
      .frame(height: 10)
      .opacity(seekable ? 1 : 0.5)
      .animation(.spring(duration: 0.3, bounce: 0.35), value: big)
      .animation(.spring(duration: 0.25, bounce: 0.2), value: app.scrub == nil)
      .accessibilityElement()
      .accessibilityLabel("Song position")
      .accessibilityValue("\(CountdownTimer.format(max(0, shown))) of \(CountdownTimer.format(total))")
      .accessibilityAdjustableAction { dir in   // VoiceOver: swipe up / down jumps 10 s
        guard seekable else { return }
        seek(elapsed + (dir == .increment ? 10 : -10))
      }
      if times {
        HStack {
          Text(CountdownTimer.format(max(0, shown))); Spacer(); Text("-" + CountdownTimer.format(max(0, total - shown)))
        }
        .font(.system(size: 9.5, weight: .medium).monospacedDigit()).foregroundStyle(Brand.islandSecondary)
      }
    }
  }
}

/// Live equaliser bars for "playing" — driven only by the playback state, never by audio capture. The bars are
/// Core Animation layers animated in the render server at 30 fps; paused = frozen low and dimmed. No app wake-ups per frame.
struct Bars: View {
  var playing: Bool
  var count = 4
  var color: Color = Brand.accent
  @Environment(\.demoClock) private var demo
  var body: some View {
    Group {
      if let demo { DemoBars(t: demo, playing: playing, count: count, color: color) } else { CABars(playing: playing, count: count, color: color) }
    }
    .opacity(playing ? 1 : 0.45)
    .animation(.easeOut(duration: 0.35), value: playing)
  }
}

struct CABars: NSViewRepresentable {
  var playing: Bool
  var count = 4
  var color: Color
  func makeNSView(context: Context) -> BarsView { BarsView(count: count) }
  func updateNSView(_ v: BarsView, context: Context) { v.color = NSColor(color); v.set(playing: playing) }
}

final class BarsView: NSView {
  private var bars: [CALayer] = []
  private var playing = false
  private static let rest: [CGFloat] = [0.35, 0.6, 0.45, 0.3]
  var color: NSColor = .white { didSet { bars.forEach { $0.backgroundColor = color.cgColor } } }
  init(count: Int) {
    super.init(frame: .zero)
    wantsLayer = true
    bars = (0..<count).map { _ in let l = CALayer(); l.anchorPoint = CGPoint(x: 0.5, y: 0); l.cornerRadius = 1; layer?.addSublayer(l); return l }
  }
  required init?(coder: NSCoder) { fatalError() }
  override func layout() {
    super.layout()
    let n = CGFloat(bars.count), gap = max(1, bounds.width * 0.14), w = (bounds.width - gap * (n - 1)) / n
    for (i, b) in bars.enumerated() {
      b.bounds = CGRect(x: 0, y: 0, width: w, height: bounds.height)
      b.position = CGPoint(x: CGFloat(i) * (w + gap) + w / 2, y: 0)
      b.cornerRadius = w / 2
      if !playing { b.transform = CATransform3DMakeScale(1, Self.rest[i % 4], 1) }
    }
  }
  func set(playing p: Bool) {
    guard p != playing || bars.first?.animation(forKey: "bar") == nil && p else { return }
    playing = p
    for (i, b) in bars.enumerated() {
      if !p {
        // Freeze: settle from where each bar is to its rest height (one short animation), then nothing runs.
        let now = b.presentation()?.value(forKeyPath: "transform.scale.y") as? CGFloat ?? Self.rest[i % 4]
        b.removeAnimation(forKey: "bar")
        b.transform = CATransform3DMakeScale(1, Self.rest[i % 4], 1)
        let settle = CABasicAnimation(keyPath: "transform.scale.y")
        settle.fromValue = now; settle.toValue = Self.rest[i % 4]; settle.duration = 0.3
        settle.timingFunction = CAMediaTimingFunction(name: .easeOut)
        b.add(settle, forKey: "settle")
        continue
      }
      b.removeAnimation(forKey: "bar")
      let a = CABasicAnimation(keyPath: "transform.scale.y")
      a.fromValue = [0.25, 0.4, 0.3, 0.2][i % 4]; a.toValue = [1.0, 0.75, 0.95, 0.65][i % 4]
      a.duration = [0.42, 0.33, 0.51, 0.38][i % 4]; a.autoreverses = true
      a.repeatCount = .infinity   // energy-ok: render-server loop, only while a song plays and the island shows it
      a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      a.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
      b.add(a, forKey: "bar")
    }
  }
}

// MARK: Shelf

struct ShelfWidget: View {
  let app: AppModel
  let actions: Actions
  @Environment(\.demoClock) private var demo
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Label("Shelf", systemImage: "tray.full.fill").font(.system(size: 12, weight: .semibold)).labelStyle(.titleAndIcon)
        Spacer()
        if !app.shelf.isEmpty && demo != nil {
          Image(systemName: "ellipsis.circle.fill").font(.system(size: 14))
        } else if !app.shelf.isEmpty {
          Menu {
            Button("AirDrop All") { actions.shelfAirDrop(app.shelf.map(\.url)) }
            Menu("Convert All") { ForEach(ConvertFormat.allCases, id: \.self) { f in Button(f.title) { actions.convert(app.shelf.map(\.url), f) } } }
            Divider()
            Button("Clear Shelf") { actions.shelfClear() }
          } label: { Image(systemName: "ellipsis.circle.fill").font(.system(size: 14)) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Shelf actions")
        }
      }
      .foregroundStyle(Brand.islandSecondary)
      if app.shelf.isEmpty {
        VStack(spacing: 6) {
          Image(systemName: "arrow.down.doc").font(.system(size: 20, weight: .medium))
          Text("Drop files on the notch").font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(Brand.islandSecondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.2), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])))
      } else {
        FitRow(items: app.shelf, itemWidth: 46) { f in FileTile(file: f, actions: actions) }
          .frame(maxHeight: .infinity)
      }
    }
  }
}

struct FileTile: View {
  let file: ShelfFile
  let actions: Actions
  var size: CGFloat = 38
  var body: some View {
    VStack(spacing: 4) {
      Image(nsImage: FileIcons.icon(for: file.url)).resizable().frame(width: size, height: size)
      Text(file.name).font(.system(size: 9.5)).lineLimit(1).truncationMode(.middle).frame(maxWidth: size + 8)
        .foregroundStyle(Brand.islandSecondary)
    }
    .contentShape(Rectangle())
    .onDrag { NSItemProvider(contentsOf: file.url) ?? NSItemProvider() }
    .onTapGesture(count: 2) { actions.shelfOpen(file.url) }
    .contextMenu {
      Button("Open") { actions.shelfOpen(file.url) }
      Button("Show in Finder") { actions.shelfReveal(file.url) }
      Button("AirDrop") { actions.shelfAirDrop([file.url]) }
      if ConvertFormat.canConvert(file.url) {
        Menu("Convert to") { ForEach(ConvertFormat.allCases, id: \.self) { f in Button(f.title) { actions.convert([file.url], f) } } }
      }
      Divider()
      Button("Remove from Shelf") { actions.shelfRemove(file) }
    }
    .help(file.name)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(file.name)
    .accessibilityAction(named: "Open") { actions.shelfOpen(file.url) }
    .accessibilityAction(named: "Remove") { actions.shelfRemove(file) }
  }
}

/// File icons from Finder. Only reads metadata the drop gave us access to; cached per path.
@MainActor enum FileIcons {
  private static var cache: [String: NSImage] = [:]
  static var stub: ((URL) -> NSImage)?   // snapshots: icons by extension without touching the disk
  static func icon(for url: URL) -> NSImage {
    if let stub { return stub(url) }
    if let i = cache[url.path] { return i }
    let i = small(FileManager.default.fileExists(atPath: url.path) ? NSWorkspace.shared.icon(forFile: url.path) : DemoData.fileIcon(url))
    cache[url.path] = i
    return i
  }

  /// Finder icons carry representations up to 1024 px; drawn at 46 pt the system may decode the largest one (and keep
  /// GPU copies). One 96 px bitmap per file is all the shelf needs.
  static func small(_ icon: NSImage, side: Int = 96) -> NSImage {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return icon }
    rep.size = NSSize(width: side / 2, height: side / 2)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    icon.draw(in: NSRect(x: 0, y: 0, width: side / 2, height: side / 2))
    NSGraphicsContext.restoreGraphicsState()
    let out = NSImage(size: rep.size); out.addRepresentation(rep)
    return out
  }
}

// MARK: Calendar

struct CalendarWidget: View {
  let app: AppModel
  let actions: Actions
  var solo = false
  var body: some View {
    if app.calendarAccess != .allowed {
      Offer(symbol: "calendar", title: "Your day, at a glance",
            text: app.calendarAccess == .denied ? "Calendar access is off. Allow it in System Settings." : "Show your next events here.",
            button: app.calendarAccess == .denied ? "Open Settings" : "Turn On Calendar", action: actions.enableCalendar)
    } else {
      HStack(alignment: .top, spacing: 12) {
        DayList(app: app, actions: actions, rows: solo ? 4 : 3)
        MiniMonth(app: app).frame(width: solo ? 170 : 140)
      }
    }
  }
}

struct DayList: View {
  let app: AppModel
  let actions: Actions
  var rows = 3
  var body: some View {
    let day = app.selectedDay, events = Agenda.events(on: day, in: app.events)
    VStack(alignment: .leading, spacing: 5) {
      HStack(alignment: .firstTextBaseline, spacing: 5) {
        Text(day, format: .dateTime.weekday(.abbreviated)).font(.system(size: 11, weight: .bold)).foregroundStyle(Brand.accent).textCase(.uppercase)
        Text(day, format: .dateTime.day()).font(.system(size: 22, weight: .bold)).contentTransition(.numericText())
        if Prefs.shared.weekNumbers {
          Text("W\(Calendar.current.component(.weekOfYear, from: day))").font(.system(size: 10, weight: .semibold)).foregroundStyle(Brand.islandSecondary)
        }
      }
      if events.isEmpty {
        VStack(alignment: .leading, spacing: 2) {
          Text("No events").font(.system(size: 12, weight: .semibold))
          Text(Calendar.current.isDateInToday(day) ? "Enjoy your free time" : "Nothing planned").font(.system(size: 10.5)).foregroundStyle(Brand.islandSecondary)
        }
        .padding(.top, 2)
      }
      ForEach(events.prefix(rows)) { e in
        HStack(spacing: 7) {
          Capsule().fill(Color(hex: e.colorHex)).frame(width: 3, height: 26)
          VStack(alignment: .leading, spacing: 0) {
            Text(e.title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
            Text(Agenda.timeLabel(e, now: Date())).font(.system(size: 10)).foregroundStyle(Brand.islandSecondary).lineLimit(1)
          }
        }
        .transition(.opacity.combined(with: .move(edge: .leading)))
      }
      if events.count > rows { Text("+\(events.count - rows) more").font(.system(size: 10)).foregroundStyle(Brand.islandSecondary) }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .contentShape(Rectangle())
    .onTapGesture(count: 2) { actions.openCalendarApp() }
    .animation(.smooth(duration: 0.25), value: day)
  }
}

/// The month grid. Two-finger scroll over it (or the chevrons) moves to the previous / next month with a short
/// spring slide (the island routes the scroll here, see `IslandController.scroll`); click a day for its events.
struct MiniMonth: View {
  let app: AppModel
  var body: some View {
    let cal = Calendar.current, g = MonthGrid(containing: app.selectedDay)
    let key = cal.component(.year, from: app.selectedDay) * 100 + cal.component(.month, from: app.selectedDay)
    VStack(spacing: 3) {
      HStack(spacing: 2) {
        Text(g.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
          .id(key).transition(.opacity)
        Spacer(minLength: 0)
        chevron("chevron.left", -1); chevron("chevron.right", 1)
      }
      ZStack {
        grid(g, cal: cal)
          .id(key)
          .transition(.asymmetric(insertion: .move(edge: app.monthStep >= 0 ? .bottom : .top).combined(with: .opacity),
                                  removal: .move(edge: app.monthStep >= 0 ? .top : .bottom).combined(with: .opacity)))
      }
      .clipped()
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Month: \(g.title)")
    .accessibilityAdjustableAction { d in step(d == .increment ? 1 : -1) }
  }

  private func step(_ n: Int) {
    app.monthStep = n
    withAnimation(.spring(duration: 0.32, bounce: 0.12)) { app.selectedDay = MonthGrid.shift(app.selectedDay, by: n) }
  }
  private func chevron(_ s: String, _ n: Int) -> some View {
    Button { step(n) } label: { Image(systemName: s).font(.system(size: 9, weight: .bold)).frame(width: 16, height: 16).contentShape(Rectangle()) }
      .buttonStyle(PressStyle()).foregroundStyle(Brand.islandSecondary)
      .help(n > 0 ? "Next month" : "Previous month")
  }

  private func grid(_ g: MonthGrid, cal: Calendar) -> some View {
    let today = cal.component(.day, from: Date()), sameMonth = cal.isDate(app.selectedDay, equalTo: Date(), toGranularity: .month)
    let selected = cal.component(.day, from: app.selectedDay)
    let busy = Set(app.events.filter { cal.isDate($0.start, equalTo: app.selectedDay, toGranularity: .month) }.map { cal.component(.day, from: $0.start) })
    return VStack(spacing: 1) {
      HStack(spacing: 0) { ForEach(Array(g.weekdaySymbols.enumerated()), id: \.offset) { Text($0.element).frame(maxWidth: .infinity) } }
        .font(.system(size: 8.5, weight: .semibold)).foregroundStyle(.white.opacity(0.4))
      ForEach(Array(g.weeks.enumerated()), id: \.offset) { _, week in
        HStack(spacing: 0) {
          ForEach(Array(week.enumerated()), id: \.offset) { _, d in
            ZStack {
              if let d {
                if sameMonth && d == today { Circle().fill(Brand.accent).frame(width: 16, height: 16) }
                else if d == selected { Circle().strokeBorder(.white.opacity(0.55), lineWidth: 1).frame(width: 16, height: 16) }
                Text("\(d)").font(.system(size: 9.5, weight: sameMonth && d == today ? .bold : .medium).monospacedDigit())
                  .foregroundStyle(sameMonth && d == today ? Brand.onAccent : .white.opacity(0.88))
                if busy.contains(d) && !(sameMonth && d == today) { Circle().fill(Brand.accent).frame(width: 3, height: 3).offset(y: 7) }
              }
            }
            .frame(maxWidth: .infinity).frame(height: 16)
            .contentShape(Rectangle())
            .onTapGesture { if let d, let date = cal.date(bySetting: .day, value: d, of: app.selectedDay) { app.selectedDay = date } }
          }
        }
      }
    }
  }
}

// MARK: Timer

struct Ring: View {
  var progress: Double
  var lineWidth: CGFloat = 5
  var body: some View {
    ZStack {
      Circle().stroke(.white.opacity(0.14), lineWidth: lineWidth)
      Circle().trim(from: 0, to: max(0.001, 1 - progress)).stroke(Brand.accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
        .rotationEffect(.degrees(-90))
    }
  }
}

struct TimerWidget: View {
  let app: AppModel
  let actions: Actions
  @Environment(\.islandOpen) private var open
  var body: some View {
    VStack(spacing: 6) {
      // Timer | Stopwatch: a small switch above the ring (a running one stays put while the other is shown).
      HStack(spacing: 2) {
        ForEach([(AppModel.TimerMode.timer, "Timer"), (.stopwatch, "Stopwatch")], id: \.1) { mode, title in
          Button { app.timerMode = mode } label: {
            Text(title).font(.system(size: 10, weight: .semibold)).padding(.horizontal, 8).frame(height: 18)
              .background(Capsule().fill(.white.opacity(app.timerMode == mode ? 0.18 : 0)))
              .foregroundStyle(app.timerMode == mode ? .white : Brand.islandSecondary)
          }
          .buttonStyle(.plain).accessibilityAddTraits(app.timerMode == mode ? .isSelected : [])
        }
      }
      .padding(2).background(Capsule().fill(.white.opacity(0.06)))
      if app.timerMode == .timer { timer } else { stopwatch }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  @ViewBuilder private var timer: some View {
    let t = app.timer
    Group {
      if open, case .running = t.state {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in face(t, ctx.date) }   // energy-ok: only while open with a running timer
      } else {
        face(t, Date())
      }
    }
    .frame(width: 58, height: 58)
    if t.isActive || t.state == .finished {
      HStack(spacing: 8) {
        if t.state == .finished {
          IslandIconButton(symbol: "checkmark", size: 26, label: "Done", action: actions.timerCancel)
        } else {
          IslandIconButton(symbol: { if case .paused = t.state { "play.fill" } else { "pause.fill" } }(), size: 26, label: "Pause or resume", action: actions.timerToggle)
          IslandIconButton(symbol: "plus", size: 26, label: "Add one minute", action: actions.timerAdd)
          IslandIconButton(symbol: "xmark", size: 26, label: "Cancel timer", action: actions.timerCancel)
        }
      }
    } else {
      HStack(spacing: 5) {
        ForEach(TimerPresets.normalized(Prefs.shared.timerPresets), id: \.self) { m in
          Button { actions.timerStart(Double(m * 60)) } label: {
            Text(TimerPresets.label(m)).font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
              .frame(minWidth: 26, maxWidth: 36).frame(height: 24)
              .background(Capsule().fill(.white.opacity(0.1)))
          }
          .buttonStyle(.plain).accessibilityLabel("Start a \(m) minute timer")
        }
      }
    }
  }

  @ViewBuilder private var stopwatch: some View {
    let w = app.stopwatch
    Group {
      if open, w.isRunning {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in watchFace(w, ctx.date) }   // energy-ok: only while open with a running stopwatch
      } else {
        watchFace(w, Date())
      }
    }
    .frame(height: 58)
    HStack(spacing: 8) {
      IslandIconButton(symbol: w.isRunning ? "pause.fill" : "play.fill", size: 26, label: w.isRunning ? "Pause" : "Start", action: actions.stopwatchToggle)
      IslandIconButton(symbol: "arrow.counterclockwise", size: 26, label: "Reset", action: actions.stopwatchReset).disabled(!w.isActive).opacity(w.isActive ? 1 : 0.4)
    }
  }

  private func watchFace(_ w: Stopwatch, _ now: Date) -> some View {
    VStack(spacing: 1) {
      Text(Stopwatch.format(w.elapsed(now: now))).font(.system(size: 24, weight: .bold).monospacedDigit()).contentTransition(.numericText())
      if case .paused = w.state { Text("Paused").font(.system(size: 9, weight: .semibold)).foregroundStyle(Brand.islandSecondary) }
    }
  }

  private func face(_ t: CountdownTimer, _ now: Date) -> some View {
    let paused: Bool = { if case .paused = t.state { true } else { false } }()
    return Ring(progress: t.progress(now: now), lineWidth: 5)
      .overlay {
        VStack(spacing: 0) {
          Text(t.isActive ? CountdownTimer.format(t.remaining(now: now)) : t.state == .finished ? "Done" : "Timer")
            .font(.system(size: 14, weight: .bold).monospacedDigit())
          if paused { Text("Paused").font(.system(size: 9, weight: .semibold)).foregroundStyle(Brand.islandSecondary) }
        }
      }
  }
}

// MARK: Clipboard (in the notch)

struct ClipboardWidget: View {
  let app: AppModel
  let actions: Actions
  var body: some View {
    if !Prefs.shared.clipboardOn {
      Offer(symbol: "doc.on.clipboard", title: "Clipboard history", text: "Keep what you copy, minus passwords.", button: "Turn On", action: actions.enableClipboard)
    } else {
      VStack(alignment: .leading, spacing: 5) {
        HStack {
          Label("Clipboard", systemImage: "doc.on.clipboard.fill").font(.system(size: 12, weight: .semibold))
          Spacer()
          Button("All ⌃⌥V") { actions.showClipboard() }.buttonStyle(.plain).font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 7).frame(height: 18).background(Capsule().fill(.white.opacity(0.1)))
        }
        .foregroundStyle(Brand.islandSecondary)
        if app.clips.items.isEmpty {
          Text(app.clipboardAccess == .denied ? "Paste access is off for Notchpod in System Settings." : "Copy something to start your history.")
            .font(.system(size: 11)).foregroundStyle(Brand.islandSecondary).frame(maxHeight: .infinity)
        }
        // Every item, scrolling when they don't fit (the system overlay scroller shows only while scrolling).
        ScrollView(.vertical) {
          LazyVStack(alignment: .leading, spacing: 5) {
            ForEach(app.clips.items) { c in
              Button { actions.copyClip(c) } label: {
                HStack(spacing: 6) {
                  ClipGlyph(item: c, size: 18)
                  Text(c.rowText).font(.system(size: 11)).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 20).contentShape(Rectangle())
              }
              .buttonStyle(.plain).help("Copy again")
            }
          }
        }
        .scrollIndicators(.automatic)
        Spacer(minLength: 0)
      }
    }
  }
}

struct ClipGlyph: View {
  let item: ClipItem
  var size: CGFloat = 18
  var body: some View {
    Group {
      if item.kind == .color, let hex = UInt32(item.text.dropFirst(), radix: 16), item.text.count == 7 {
        RoundedRectangle(cornerRadius: size * 0.25).fill(Color(hex: hex))
      } else {
        RoundedRectangle(cornerRadius: size * 0.25).fill(.white.opacity(0.1))
          .overlay(Image(systemName: item.kind.symbol).font(.system(size: size * 0.5, weight: .semibold)))
      }
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

/// A widget whose feature is off: one line and one button that turns it on (and asks for the permission then).
struct Offer: View {
  let symbol: String, title: String, text: String, button: String
  let action: () -> Void
  var body: some View {
    VStack(spacing: 6) {
      Image(systemName: symbol).font(.system(size: 20, weight: .medium)).foregroundStyle(Brand.accent)
      Text(title).font(.system(size: 12, weight: .semibold))
      Text(text).font(.system(size: 10.5)).foregroundStyle(Brand.islandSecondary).multilineTextAlignment(.center).lineLimit(2)
      Button(button, action: action).buttonStyle(.plain).font(.system(size: 11, weight: .semibold))
        .foregroundStyle(Brand.onAccent).padding(.horizontal, 10).frame(height: 22).background(Capsule().fill(Brand.accent))
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

// MARK: Compact (a live activity at rest) and wings

/// The glyph of a live activity: the pill's left side, and all the bubble shows.
struct LiveGlyph: View {
  let kind: AppModel.Compact?
  let app: AppModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var body: some View {
    switch kind {
    case .music:
      Artwork(image: app.artwork ?? app.themeArtwork, size: 22).id(app.nowPlaying?.title ?? "")
        .transition(reduceMotion ? AnyTransition.opacity : AnyTransition(.blurReplace))   // a new song blurs in
        .animation(.smooth(duration: 0.23), value: app.nowPlaying?.title)
    case .timer: Ring(progress: app.timer.progress(now: app.tick), lineWidth: 2.5).frame(width: 18, height: 18)
    case .calendar: Image(systemName: "calendar").font(.system(size: 14, weight: .semibold)).foregroundStyle(Brand.accent)
    case .stopwatch: Image(systemName: "stopwatch.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(Brand.accent)
    case .hotspot: Image(systemName: "personalhotspot").font(.system(size: 12, weight: .bold)).foregroundStyle(.green)
    case .capture:
      Image(systemName: app.capture.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(app.capture.camera ? Color.green : .orange)
    case .agent:
      if let s = app.agentLive { AgentGlyph(agent: s.agent, state: s.displayKind, size: 17) }
    case .download:
      Ring(progress: 1 - (app.downloads.first?.fraction ?? 0), lineWidth: 2.5).frame(width: 16, height: 16)
        .overlay(Image(systemName: "arrow.down").font(.system(size: 7.5, weight: .heavy)).foregroundStyle(Brand.accent))
    case nil: EmptyView()
    }
  }
}

/// The second live activity's round bubble right of the pill: its glyph only.
struct BubbleContent: View {
  let model: IslandModel
  let app: AppModel
  var body: some View {
    LiveGlyph(kind: model.lastBubble, app: app)
      .frame(width: model.layout.core.height, height: model.layout.core.height)
      .foregroundStyle(.white)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(model.lastBubble.map { "Also: \(CompactContent.title($0, app: app))" } ?? "")
  }
}

struct CompactContent: View {
  let model: IslandModel
  let app: AppModel
  /// Changed once a second by the app only while a timer runs and the compact island shows it (no clock otherwise).
  var tickDate: Date { app.tick }
  var body: some View {
    let l = model.layout, side = model.compactSide
    HStack(spacing: 0) {
      LiveGlyph(kind: model.lastCompact, app: app)
      .frame(width: side - CompactContent.outer - CompactContent.inner, alignment: .leading)
      .padding(.leading, CompactContent.outer).padding(.trailing, CompactContent.inner)
      Color.clear.frame(width: l.core.width)
      Group {
        switch model.lastCompact {
        case .music: Bars(playing: app.isPlaying && model.compactLive, color: app.tint).frame(width: 18, height: 14)
        case .timer:
          Text(app.timer.state == .finished ? "Done" : CountdownTimer.format(app.timer.remaining(now: tickDate)))
            .font(CompactContent.font).foregroundStyle(Brand.accent).contentTransition(.numericText(countsDown: true))
        case .calendar:
          let _ = app.agendaTick   // re-render when an event starts or ends
          Text(app.headline.map { Agenda.compactLabel($0, now: app.clock()) } ?? "").font(CompactContent.font)
        case .agent:
          Text(CompactContent.agentText(app)).font(CompactContent.font)
            .foregroundStyle(app.agentLive?.attention == true ? Color.orange : .white).contentTransition(.opacity)
        case .download:
          Text(CompactContent.downloadText(app)).font(CompactContent.font)
        case .capture: Text(app.capture.short).font(CompactContent.font)
        case .stopwatch:
          Text(Stopwatch.format(app.stopwatch.elapsed(now: tickDate))).font(CompactContent.font).foregroundStyle(Brand.accent)
            .contentTransition(.numericText())
        case .hotspot: Text("Hotspot").font(CompactContent.font)
        case nil: EmptyView()
        }
      }
      .lineLimit(1)
      .frame(width: side - CompactContent.outer - CompactContent.inner, alignment: .trailing)
      .padding(.leading, CompactContent.inner).padding(.trailing, CompactContent.outer)
    }
    .foregroundStyle(.white)
    .frame(height: l.core.height)
    .accessibilityElement(children: .combine)
    .accessibilityLabel(label)
  }
  /// Ears + inset on the outer side, a small gap next to the camera (matches `IslandLayout.compactSide`).
  static let outer: CGFloat = 22, inner: CGFloat = 6
  static let font = Font.system(size: 12, weight: .semibold).monospacedDigit()
  /// The side a live activity needs for its text (measured, so "10:30" or "in 5 min" is never clipped).
  @MainActor static func side(for c: AppModel.Compact?, app: AppModel) -> CGFloat {
    switch c {
    case .timer: return IslandLayout.compactSide(content: textWidth(CountdownTimer.format(max(app.timer.remaining(now: Date()), 600)), size: 12, mono: true))
    case .calendar: return IslandLayout.compactSide(content: textWidth(app.headline.map { Agenda.compactLabel($0, now: app.clock()) } ?? "", size: 12, mono: true))
    case .agent: return IslandLayout.compactSide(content: textWidth(agentText(app), size: 12, mono: true))
    case .download: return IslandLayout.compactSide(content: textWidth(downloadText(app), size: 12, mono: true))
    case .capture: return IslandLayout.compactSide(content: textWidth(app.capture.short, size: 12, mono: true))
    case .stopwatch: return IslandLayout.compactSide(content: textWidth(Stopwatch.format(max(app.stopwatch.elapsed(now: Date()), 600)), size: 12, mono: true))
    case .hotspot: return IslandLayout.compactSide(content: textWidth("Hotspot", size: 12, mono: true))
    default: return IslandLayout.compactWing
    }
  }
  /// "Editing", "Approve?", "Running +1" (two sessions at work). Never a file name: the closed notch is public.
  @MainActor static func agentText(_ app: AppModel) -> String {
    guard let s = app.agentLive else { return "" }
    return AgentCenter.status(s) + (app.agentLiveCount > 1 ? " +\(app.agentLiveCount - 1)" : "")
  }
  @MainActor static func downloadText(_ app: AppModel) -> String {
    guard let d = app.downloads.first else { return "" }
    return (d.fraction.map { "\(Int($0 * 100)) %" } ?? byteText(d.bytes)) + (app.downloads.count > 1 ? " +\(app.downloads.count - 1)" : "")
  }
  private var label: String { model.lastCompact.map { Self.title($0, app: app) } ?? "" }
  @MainActor static func title(_ k: AppModel.Compact, app: AppModel) -> String {
    switch k {
    case .music: "Now playing: \(app.nowPlaying?.title ?? "")"
    case .timer: "Timer: \(CountdownTimer.format(app.timer.remaining(now: Date()))) left"
    case .calendar: "Next: \(app.headline?.title ?? "")"
    case .agent: "\(app.agentLive?.agent.title ?? "Agent"): \(CompactContent.agentText(app))"
    case .download: "Downloading \(app.downloads.first?.name ?? ""): \(CompactContent.downloadText(app))"
    case .capture: "\(app.capture.what) in use\(app.capture.app.map { " by \($0)" } ?? "")"
    case .stopwatch: "Stopwatch: \(Stopwatch.format(app.stopwatch.elapsed(now: Date())))"
    case .hotspot: "Using a hotspot"
    }
  }
}

/// Width of a one-line label in the island's font (wings and live activities size themselves to it).
@MainActor func textWidth(_ s: String, size: CGFloat, weight: NSFont.Weight = .semibold, mono: Bool = false) -> CGFloat {
  let f = mono ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
  return ceil((s as NSString).size(withAttributes: [.font: f]).width)
}

struct WingContent: View {
  let model: IslandModel
  var body: some View {
    if let w = model.lastWing {
      WingView(wing: w, coreWidth: model.layout.core.width, height: model.layout.core.height, style: model.layout.config.wingStyle, side: model.wingSide)
    }
  }
}

struct WingView: View {
  let wing: Wing
  let coreWidth: CGFloat
  let height: CGFloat
  var style: WingStyle = .beside
  var side: CGFloat?

  /// Each half's content width (icon + label, value + level bar) and the side that holds it with insets.
  @MainActor static func side(for w: Wing) -> CGFloat {
    let icon = NSImage(systemSymbolName: w.symbol, accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: 13, weight: .semibold))?.size.width ?? 15
    let left = max(15, icon) + 6 + textWidth(w.label, size: 12)
    let right = w.ringFrom != nil ? textWidth(w.value, size: 12, mono: true) + 6 + 16 : max(textWidth(w.value, size: 12, mono: true), w.level == nil ? 0 : 44)
    return IslandLayout.wingSide(content: max(left, right))
  }

  var body: some View {
    let side = side ?? Self.side(for: wing)
    Group {
      if style == .below {
        VStack(spacing: 0) {
          Color.clear.frame(height: height)
          HStack(spacing: 8) {
            icon
            Text(wing.label).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 4)
            value
          }
          .padding(.horizontal, 18).frame(height: 30)
        }
      } else {
        // Outer side: the ear (10) + the inset after the curve; inner side: 8 pt to the camera housing.
        let outer = 10 + IslandLayout.wingInset, inner: CGFloat = 8
        HStack(spacing: 0) {
          HStack(spacing: 6) {
            icon
            Text(wing.label).font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.tail)
          }
          .frame(width: side - outer - inner, alignment: .leading).padding(.leading, outer).padding(.trailing, inner)
          Color.clear.frame(width: coreWidth)
          value.frame(width: side - outer - inner, alignment: .trailing).padding(.leading, inner).padding(.trailing, outer)
        }
        .frame(height: height)
      }
    }
    .foregroundStyle(.white)
    .accessibilityElement(children: .combine)
    .accessibilityLabel("\(wing.label), \(wing.value)")
  }

  @ViewBuilder private var icon: some View {
    if wing.kind == .unlock {
      UnlockGlyph().font(.system(size: 13, weight: .semibold)).foregroundStyle(tint).frame(width: 15)
    } else {
      Image(systemName: wing.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(tint).frame(minWidth: 15)   // wide product symbols (Powerbeats) keep their gap
    }
  }
  @ViewBuilder private var value: some View {
    if let from = wing.ringFrom, let to = wing.level {
      HStack(spacing: 6) {
        Text(wing.value).font(.system(size: 12, weight: .semibold).monospacedDigit()).lineLimit(1)
        RingDraw(from: from, to: to, tint: tint).frame(width: 16, height: 16).id("\(wing.label)\(from)\(to)")
      }
    } else { bar }
  }
  private var bar: some View {
    VStack(alignment: .trailing, spacing: 3) {
      Text(wing.value).font(.system(size: 12, weight: .semibold).monospacedDigit()).lineLimit(1).contentTransition(.numericText())
      if let lvl = wing.level {
        Capsule().fill(.white.opacity(0.2)).frame(width: 44, height: 3)
          .overlay(alignment: .leading) { Capsule().fill(barTint).frame(width: 44 * lvl, height: 3) }
      }
    }
  }
  private var tint: Color {
    switch wing.tint { case .white: .white; case .green: .green; case .orange: .orange; case .red: .red }
  }
  private var barTint: Color { wing.tint == .white ? Brand.accent : tint }
}

/// The unlock pop-up's lock: closed as the pop-up grows, then it opens (Face ID-style).
struct UnlockGlyph: View {
  @State private var open = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var body: some View {
    Image(systemName: open ? "lock.open.fill" : "lock.fill")
      .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
      .task { try? await Task.sleep(for: .seconds(0.3)); open = true }
      .accessibilityHidden(true)
  }
}

/// A battery ring whose stroke draws from `from` to `to` as it appears (an accessory connecting or leaving).
struct RingDraw: View {
  let from: Double, to: Double
  let tint: Color
  @State private var p: Double?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var body: some View {
    ZStack {
      Circle().stroke(.white.opacity(0.18), lineWidth: 2.5)
      Circle().trim(from: 0, to: max(0.001, p ?? from)).stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
    }
    .onAppear { if reduceMotion { p = to } else { withAnimation(.easeOut(duration: 0.5).delay(0.15)) { p = to } } }
    .accessibilityHidden(true)
  }
}

extension String { var nonEmpty: String? { isEmpty ? nil : self } }

/// The experimental lock-screen row (Settings › Lock Screen): battery and the current song.
struct LockRow: View {
  let app: AppModel
  var body: some View {
    HStack(spacing: 14) {
      if let p = app.power {
        Label("\(p.percent) %", systemImage: p.onAC ? "battery.100percent.bolt" : "battery.75percent")
      }
      if let n = app.nowPlaying {
        Divider().frame(height: 16).overlay(.white.opacity(0.3))
        Label("\(n.title) · \(n.artist)", systemImage: n.playing ? "play.fill" : "pause.fill").lineLimit(1)
      }
    }
    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
    .padding(.horizontal, 16).frame(height: 36)
    .background(Capsule().fill(.black.opacity(0.55)))
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

/// As many items as fit the width, then a "+N" chip — no scroll view, so nothing can run past the card (and every
/// file shown is a real drag source). The full list stays in the shelf's menu and the Pocket.
struct FitRow<Item: Identifiable, Tile: View>: View {
  let items: [Item]
  let itemWidth: CGFloat
  @ViewBuilder let tile: (Item) -> Tile
  var body: some View {
    GeometryReader { g in
      let fit = max(1, Int((g.size.width + 4) / (itemWidth + 4)))
      let shown = items.count > fit ? fit - 1 : items.count
      HStack(spacing: 4) {
        ForEach(items.prefix(shown)) { tile($0).frame(width: itemWidth) }
        if items.count > shown {
          Text("+\(items.count - shown)").font(.system(size: 13, weight: .semibold)).foregroundStyle(Brand.islandSecondary)
            .frame(width: itemWidth - 6, height: 38).background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(0.08)))
            .padding(.bottom, 14)
            .accessibilityLabel("\(items.count - shown) more files")
        }
      }
      .frame(width: g.size.width, height: g.size.height, alignment: .leading)
    }
  }
}

