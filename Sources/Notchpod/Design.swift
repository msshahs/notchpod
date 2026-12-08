import AppKit
import NotchpodCore
import SwiftUI

/// Notchpod's look: the island is solid black like Apple's (and like the camera housing), white text on it,
/// and one accent for the single live value (volume level, timer ring, music bars, the main button).
/// Default accent "Pod" lime. Windows (tour, Settings) use system backgrounds with a quiet night/dawn artwork.
enum Brand {
  /// The accent on black (the island) is always the bright value; on window backgrounds in light mode the
  /// darker `accentText` keeps text and small marks at ≥ 4.5:1.
  @MainActor static var accent: Color { Color(hex: Prefs.shared.accent.hex) }
  @MainActor static var accentText: Color {
    let hex = Prefs.shared.accent.hex
    return dynamic(light: darker(hex), dark: hex)
  }
  /// Text/icons on top of an accent fill.
  static let onAccent = Color.black

  static let island = Color.black
  static let islandCard = Color.white.opacity(0.08)       // widget cards inside the island
  static let islandLine = Color.white.opacity(0.10)
  static let islandText = Color.white
  static let islandSecondary = Color.white.opacity(0.58)

  enum Font {
    static let display = SwiftUI.Font.system(size: 28, weight: .bold)
    static let title = SwiftUI.Font.system(size: 22, weight: .bold)
    static let body = SwiftUI.Font.system(size: 14)
    static let wordmark = SwiftUI.Font.system(size: 15, weight: .semibold, design: .rounded)
  }

  /// Public pages, opened in the browser (the app itself never connects).
  static let sourceURL: URL? = URL(string: "https://github.com/msshahs/notchpod")
  static let privacyURL = URL(string: "https://notchpod.pages.dev/privacy/")!

  static func dynamic(light: UInt32, dark: UInt32) -> Color {
    Color(nsColor: NSColor(name: nil) { $0.isDark ? NSColor(hex: dark) : NSColor(hex: light) })
  }
  /// The same hue, dark enough for text on a light window (multiplies RGB, keeps hue).
  static func darker(_ hex: UInt32) -> UInt32 {
    if hex == Accent.white.hex { return 0x3A3A3C }
    let k = 0.48
    let r = UInt32(Double(hex >> 16 & 0xFF) * k), g = UInt32(Double(hex >> 8 & 0xFF) * k), b = UInt32(Double(hex & 0xFF) * k)
    return r << 16 | g << 8 | b
  }
}

extension NSAppearance { var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua } }
extension NSColor {
  convenience init(hex: UInt32, alpha: CGFloat = 1) {
    self.init(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
  }
}
extension Color { init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) } }

extension Accent {
  var title: String {
    switch self { case .champagne: "Champagne"; case .sky: "Sky"; case .violet: "Violet"; case .pink: "Pink"; case .orange: "Orange"; case .white: "Mono" }
  }
}

// MARK: - The island as a SwiftUI shape (previews, tour, snapshots): the same outline as the live CAShapeLayer.

struct IslandShape: Shape {
  var top: CGFloat = 6
  var bottom: CGFloat = 14
  func path(in rect: CGRect) -> Path {
    // Core paths are y-up; flip into SwiftUI's y-down rect.
    let p = islandPath(in: CGRect(origin: .zero, size: rect.size), top: top, bottom: bottom)
    var t = CGAffineTransform(translationX: rect.minX, y: rect.maxY).scaledBy(x: 1, y: -1)
    return Path(p.copy(using: &t) ?? p)
  }
  var animatableData: AnimatablePair<CGFloat, CGFloat> {
    get { AnimatablePair(top, bottom) }
    set { top = newValue.first; bottom = newValue.second }
  }
}

// MARK: - Controls

/// Capsule buttons. Prominent = accent fill with black text (the one main action); plain = a quiet tinted capsule.
struct BrandButtonStyle: ButtonStyle {
  var prominent = false
  var wide = false
  var small = false
  @Environment(\.isEnabled) private var enabled
  @Environment(\.colorSchemeContrast) private var contrast

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(small ? .system(size: 12, weight: .semibold) : .system(size: 14, weight: .semibold))
      .foregroundStyle(prominent ? AnyShapeStyle(Brand.onAccent) : AnyShapeStyle(.primary))
      .padding(.horizontal, small ? 11 : 18).frame(height: small ? 26 : 38)
      .frame(minWidth: wide ? 240 : nil)
      .background {
        if prominent {
          Capsule().fill(Brand.accent)
            .overlay(Capsule().strokeBorder(.black.opacity(contrast == .increased ? 0.6 : 0.08), lineWidth: 1))
            .shadow(color: Brand.accent.opacity(0.35), radius: 8, y: 3)
        } else {
          Capsule().fill(Color.primary.opacity(configuration.isPressed ? 0.14 : 0.07))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(contrast == .increased ? 0.5 : 0.1), lineWidth: 1))
        }
      }
      .contentShape(Capsule())
      .scaleEffect(configuration.isPressed ? 0.97 : 1)
      .opacity(enabled ? 1 : 0.45)
      .animation(.spring(duration: 0.18), value: configuration.isPressed)
  }
}

/// Round icon button used inside the island: white on a faint disc (`plain`: no disc until hovered). Presses scale
/// down with a quick spring; symbol changes (play ↔ pause) morph.
struct IslandIconButton: View {
  let symbol: String
  var size: CGFloat = 28
  var label: String
  var plain = false
  let action: () -> Void
  @State private var hover = false
  @Environment(\.isEnabled) private var enabled
  var body: some View {
    Button(action: action) {
      // Symbol changes (play ↔ pause) cross-fade with a small scale. (Not `.symbolEffect`: its renderer keeps a
      // resource timer alive that woke the app ~0.25×/s while music played, measured with energy-check.)
      ZStack {
        Image(systemName: symbol).font(.system(size: size * (plain ? 0.5 : 0.42), weight: .semibold))
          .id(symbol).transition(.scale(scale: 0.6).combined(with: .opacity))
      }
      .animation(.spring(duration: 0.25, bounce: 0.3), value: symbol)
        .frame(width: size, height: size)
        .background(Circle().fill(.white.opacity(hover ? 0.2 : plain ? 0 : 0.12)))
        .contentShape(Circle())
    }
    .buttonStyle(PressStyle())
    .foregroundStyle(.white)
    .opacity(enabled ? 1 : 0.3)
    .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    .accessibilityLabel(label)
    .help(label)
  }
}

/// Press feedback for any island button: a small spring scale, nothing while idle.
struct PressStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed ? 0.88 : 1)
      .animation(.spring(duration: 0.2, bounce: 0.3), value: configuration.isPressed)
  }
}

/// ⓘ next to a row: short help on demand (NotchNook pattern), so the page itself stays clean.
struct InfoButton: View {
  let text: String
  @State private var shown = false
  var body: some View {
    Button { shown.toggle() } label: { Image(systemName: "info.circle").foregroundStyle(.secondary) }
      .buttonStyle(.plain)
      .accessibilityLabel("More info")
      .help(text)
      .popover(isPresented: $shown, arrowEdge: .trailing) {
        Text(text).font(.callout).fixedSize(horizontal: false, vertical: true).frame(width: 260).padding(14)
      }
  }
}

/// Settings page header and sidebar icon: one colour per page, white symbol on a squircle.
struct SquircleIcon: View {
  let symbol: String
  let colors: [Color]
  var size: CGFloat = 20
  var body: some View {
    RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
      .fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
      .overlay(Image(systemName: symbol).font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white))
      .frame(width: size, height: size)
      .accessibilityHidden(true)
  }
}

/// A desktop wallpaper for previews (tour stage, Settings live previews): dusk blue with a lime and a rose glow,
/// so a black island reads clearly. Static.
struct Wallpaper: View {
  var dim = false
  var body: some View {
    ZStack {
      LinearGradient(colors: [Color(hex: 0x101A3C), Color(hex: 0x2B3F8C), Color(hex: 0x6E86D6)], startPoint: .top, endPoint: .bottom)
      RadialGradient(colors: [Color(hex: Brand.podHex).opacity(0.55), .clear], center: UnitPoint(x: 0.12, y: 1.05), startRadius: 0, endRadius: 360)
      RadialGradient(colors: [Color(hex: 0xFF6FAE).opacity(0.45), .clear], center: UnitPoint(x: 0.95, y: 0.75), startRadius: 0, endRadius: 320)
      RadialGradient(colors: [Color.white.opacity(0.18), .clear], center: UnitPoint(x: 0.5, y: 0.0), startRadius: 0, endRadius: 260)
      if dim { Color.black.opacity(0.25) }
    }
    .accessibilityHidden(true)
  }
}

/// The window artwork behind the tour: ink night (dark) or soft dawn (light) with faint glows. Static.
struct TourBackground: View {
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  var body: some View {
    let dark = scheme == .dark
    ZStack {
      LinearGradient(colors: dark ? [Color(hex: 0x0B0D12), Color(hex: 0x141824)] : [Color(hex: 0xF6F7F2), Color(hex: 0xE9EEF6)],
                     startPoint: .top, endPoint: .bottom)
      if !reduceTransparency {
        RadialGradient(colors: [Color(hex: Brand.podHex).opacity(dark ? 0.16 : 0.32), .clear], center: UnitPoint(x: 0.1, y: 0.95), startRadius: 0, endRadius: 460)
        RadialGradient(colors: [Color(hex: 0x5AC8FA).opacity(dark ? 0.12 : 0.22), .clear], center: UnitPoint(x: 0.95, y: 0.05), startRadius: 0, endRadius: 420)
      }
    }
    .ignoresSafeArea()
    .accessibilityHidden(true)
  }
}

/// Our switch. The macOS 26 system switch (`.toggleStyle(PodSwitch())`) costs ~150 MB of graphics memory while it is on
/// screen (measured with `-memoryProbe YES`: plain window 22 MB, one system switch 178 MB, checkbox 33 MB), so Settings
/// and the tour draw this one instead: same size and behaviour, accent fill, VoiceOver as a toggle.
struct PodSwitch: ToggleStyle {
  @Environment(\.isEnabled) private var enabled
  @Environment(\.colorSchemeContrast) private var contrast
  func makeBody(configuration c: Configuration) -> some View {
    HStack(spacing: 8) {
      c.label
      ZStack(alignment: c.isOn ? .trailing : .leading) {
        Capsule().fill(c.isOn ? AnyShapeStyle(Brand.accentText) : AnyShapeStyle(Color.primary.opacity(0.16)))
          .overlay(Capsule().strokeBorder(Color.primary.opacity(contrast == .increased ? 0.6 : 0.08), lineWidth: 1))
        Circle().fill(.white).shadow(color: .black.opacity(0.25), radius: 1.5, y: 1).padding(2)
      }
      .frame(width: 38, height: 22)
      .opacity(enabled ? 1 : 0.45)
    }
    // The label toggles too, like a checkbox's (audit: a click on "Spotify" in Exceptions did nothing).
    .contentShape(Rectangle())
    .onTapGesture { withAnimation(.spring(duration: 0.22, bounce: 0.2)) { c.isOn.toggle() } }
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isToggle)
    .accessibilityValue(c.isOn ? "On" : "Off")
    .accessibilityAction { c.isOn.toggle() }
  }
}
