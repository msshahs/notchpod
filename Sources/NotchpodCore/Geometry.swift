import CoreGraphics

/// What the app reads from one `NSScreen`, as plain values so the layout can be unit-tested.
public struct ScreenInfo: Equatable, Sendable {
  public var id: UInt32            // CGDirectDisplayID
  public var frame: CGRect
  public var visibleFrame: CGRect
  public var safeAreaTop: CGFloat
  public var auxLeftWidth: CGFloat?   // auxiliaryTopLeftArea?.width
  public var auxRightWidth: CGFloat?  // auxiliaryTopRightArea?.width
  public var isBuiltin: Bool
  public var uuid: String          // CGDisplayCreateUUIDFromDisplayID: stable across reconnects (the id is not)

  public init(id: UInt32, frame: CGRect, visibleFrame: CGRect, safeAreaTop: CGFloat,
              auxLeftWidth: CGFloat?, auxRightWidth: CGFloat?, isBuiltin: Bool, uuid: String = "") {
    self.id = id; self.frame = frame; self.visibleFrame = visibleFrame; self.safeAreaTop = safeAreaTop
    self.auxLeftWidth = auxLeftWidth; self.auxRightWidth = auxRightWidth; self.isBuiltin = isBuiltin
    self.uuid = uuid.isEmpty ? String(id) : uuid
  }

  /// The hardware notch in screen coordinates, or nil. Strict check (NotchDrop's): inset AND both side areas.
  public var notchRect: CGRect? {
    guard safeAreaTop > 0, let l = auxLeftWidth, let r = auxRightWidth, l > 0, r > 0 else { return nil }
    let w = frame.width - l - r
    guard w > 0 else { return nil }
    return CGRect(x: frame.midX - w / 2, y: frame.maxY - safeAreaTop, width: w, height: safeAreaTop)
  }

  /// 0 when the menu bar auto-hides.
  public var menuBarHeight: CGFloat { max(0, frame.maxY - visibleFrame.maxY) }
}

/// The island's visual states. Sizes are computed from these, one value drives the whole morph.
/// `compact` is a live activity at rest (music, timer, next event): the notch plus two small wings.
/// `peek` and `compactPeek` are the hover swell of the closed and the compact island (Atoll-style first stage).
public enum IslandState: Equatable, Sendable, CaseIterable {
  case closed, peek, compact, compactPeek, wing, open
  /// Grow order: a morph up this list uses the open spring, down it the close spring.
  public var rank: Int { switch self { case .closed: 0; case .peek: 1; case .compact: 2; case .compactPeek: 3; case .wing: 4; case .open: 5 } }
}

/// Where pop-ups grow: beside the notch (Alcove-style wings) or below it, never over menu-bar items.
public enum WingStyle: String, CaseIterable, Sendable { case beside, below }

/// What can change the island's geometry: the open size (from the widget layout), the pop-up style and
/// Island Mac mode (Apple's own capsule takes the notch spot; we sit to its right), and whether a screen without a
/// notch draws a black pill at rest (Settings › Displays › Show; Only on hover draws nothing).
public struct IslandConfig: Equatable, Sendable {
  public var openSize: CGSize
  public var wingStyle: WingStyle
  public var islandMac: Bool
  public var restPill: Bool
  public init(openSize: CGSize = IslandLayout.openSize, wingStyle: WingStyle = .beside, islandMac: Bool = false, restPill: Bool = false) {
    self.openSize = openSize; self.wingStyle = wingStyle; self.islandMac = islandMac; self.restPill = restPill
  }
}

public struct ShapeSize: Equatable, Sendable {
  public var width: CGFloat, height: CGFloat, topRadius: CGFloat, bottomRadius: CGFloat
  public init(width: CGFloat, height: CGFloat, topRadius: CGFloat, bottomRadius: CGFloat) {
    self.width = width; self.height = height; self.topRadius = topRadius; self.bottomRadius = bottomRadius
  }
}

/// Layout of the island on one screen.
public struct IslandLayout: Equatable, Sendable {
  public static let wingWidth: CGFloat = 150       // widest pop-up side (the panel holds it); each wing is sized to its text
  public static let wingMinSide: CGFloat = 78      // narrowest pop-up side
  public static let compactWing: CGFloat = 50      // each side of a live activity: artwork / ring / bars
  /// Hover swell: the drawn island grows by the same amount past the hardware notch on the left, the right and the
  /// bottom (the old +10 % width grew only ~1.4 pt past the notch at the sides but 5 pt down).
  public static let swellOutset: CGFloat = 8
  /// The live activity's content grows with its swell.
  public static let swellContentScale: CGFloat = 1.05
  /// Space between the island's side edge (below the ears) and its content: content starts after the bottom curve.
  public static let wingInset: CGFloat = 14
  public static let islandCapsule = CGSize(width: 58, height: 31)   // Apple's idle island (estimated)
  public static let openSize = CGSize(width: 480, height: 150)
  public static let shadowPad: CGFloat = 24        // room for the open shadow inside the fixed panel
  public static let fallbackCore: CGFloat = 40     // virtual "notch" width on screens without one
  public static let fallbackHeight: CGFloat = 24   // pill height when the menu bar auto-hides
  public static let notchSize = CGSize(width: 185, height: 32)   // the 14/16-inch notch: the rest pill's proportions

  public let screen: ScreenInfo
  public let config: IslandConfig
  public let hasNotch: Bool
  /// A screen without a notch in Show mode: a notch-shaped black pill at rest, so the island is visibly there.
  public let pill: Bool
  /// The real notch, or a virtual centre block at the top edge on screens without one.
  public let core: CGRect

  public init(screen: ScreenInfo, config: IslandConfig = IslandConfig()) {
    self.screen = screen; self.config = config
    let h = screen.menuBarHeight > 0 ? screen.menuBarHeight : Self.fallbackHeight
    if config.islandMac && screen.isBuiltin {
      // Apple's island owns the notch spot and sits above our window: draw nothing at rest, anchor to its right.
      let capsule = screen.notchRect ?? CGRect(x: screen.frame.midX - Self.islandCapsule.width / 2, y: screen.frame.maxY - h,
                                              width: Self.islandCapsule.width, height: h)
      hasNotch = false; pill = false
      core = CGRect(x: capsule.maxX + 8, y: screen.frame.maxY - h, width: Self.fallbackCore, height: h)
    } else if let n = screen.notchRect {
      hasNotch = true; pill = false; core = n
    } else {
      hasNotch = false; pill = config.restPill
      let w = pill ? (Self.notchSize.width * h / Self.notchSize.height).rounded() : Self.fallbackCore
      core = CGRect(x: screen.frame.midX - w / 2, y: screen.frame.maxY - h, width: w, height: h)
    }
  }

  public func shape(_ state: IslandState) -> ShapeSize {
    switch state {
    case .closed:
      // Never wider than the hardware notch, so no black edge ever shows over the menu bar.
      // Without a notch: the pill in Show mode, else nothing (width 0) and hover uses `hotRect` instead.
      return drawsCore ? ShapeSize(width: core.width, height: core.height, topRadius: 6, bottomRadius: 12)
                      : ShapeSize(width: 0, height: core.height, topRadius: 0, bottomRadius: 0)
    case .peek:
      // The closed notch swollen evenly (`swellOutset` left, right and down past the notch); the open morph continues
      // from this shape. The ears sit outside the drawn body, so they are added on top.
      return Self.swollen(body: drawsCore ? core.width : 120, height: core.height, topRadius: 8, bottomRadius: 13)
    case .compact, .compactPeek:
      return compactShape(side: Self.compactWing, swollen: state == .compactPeek)
    case .wing:
      return wingShape(side: Self.wingWidth)
    case .open:
      return ShapeSize(width: max(config.openSize.width, core.width + 2 * Self.wingWidth), height: max(config.openSize.height, core.height + 100),
                       topRadius: IslandSize.ear, bottomRadius: IslandSize.openBottomRadius)
    }
  }

  /// The live activity at rest (`swollen`: its hover swell), `side` pt on each side of the notch.
  public func compactShape(side: CGFloat, swollen: Bool = false) -> ShapeSize {
    let w = core.width + 2 * min(max(side, Self.compactWing), Self.wingWidth)
    return swollen ? Self.swollen(body: w - 2 * 10, height: core.height, topRadius: 10, bottomRadius: 14)
                   : ShapeSize(width: w, height: core.height, topRadius: 10, bottomRadius: 12)
  }

  /// A shape whose drawn body is `body` + `swellOutset` on each side and `height` + `swellOutset` tall.
  static func swollen(body: CGFloat, height: CGFloat, topRadius: CGFloat, bottomRadius: CGFloat) -> ShapeSize {
    ShapeSize(width: body + 2 * (swellOutset + topRadius), height: height + swellOutset, topRadius: topRadius, bottomRadius: bottomRadius)
  }

  /// The side a live activity needs for content `content` pt wide: ears, a small inset, the content, a gap to the camera.
  public static func compactSide(content: CGFloat) -> CGFloat {
    min(max((10 + 12 + content + 6).rounded(.up), compactWing), wingWidth)
  }

  /// A state's shape with a content-sized side (pop-ups and live activities); other states ignore `side`.
  public func shape(_ state: IslandState, side: CGFloat?) -> ShapeSize {
    guard let side else { return shape(state) }
    switch state {
    case .wing: return wingShape(side: side)
    case .compact, .compactPeek: return compactShape(side: side, swollen: state == .compactPeek)
    default: return shape(state)
    }
  }

  /// A pop-up sized to its content: `side` pt on each side of the notch (clamped), or the "below" shape.
  public func wingShape(side: CGFloat) -> ShapeSize {
    if config.wingStyle == .below {
      return ShapeSize(width: max(core.width + 40, 240), height: core.height + 30, topRadius: 10, bottomRadius: 16)
    }
    return ShapeSize(width: core.width + 2 * min(max(side, Self.wingMinSide), Self.wingWidth), height: core.height, topRadius: 10, bottomRadius: 14)
  }

  /// The side a pop-up needs for content `content` pt wide (the wider of its two halves): the inset after the curve,
  /// the content, and a small gap to the camera housing. Wider than `wingWidth` only truncates.
  public static func wingSide(content: CGFloat) -> CGFloat {
    min(max((10 + wingInset + content + 8).rounded(.up), wingMinSide), wingWidth)
  }

  /// The smallest window a state needs, top-centred on the notch. The panel is the union of these (`panelFrame`).
  public func windowFrame(_ state: IslandState) -> CGRect {
    let s = shape(state)
    let pad: CGFloat = state == .open ? Self.shadowPad : 0
    var w = s.width + 2 * pad, h = s.height + pad
    if state == .closed { w = max(w, hotSize.width); h = max(h, hotSize.height) }
    // No rounding: notch edges sit on half points (e.g. x = 663.5 on a 14-inch); Retina draws those pixel-exact.
    return CGRect(x: core.midX - w / 2, y: screen.frame.maxY - h, width: w, height: h)
  }

  /// Hover target while closed: the notch itself, or a thin invisible strip at the top edge.
  public var hotSize: CGSize { drawsCore ? core.size : CGSize(width: 200, height: 6) }
  /// The closed island is drawn (the notch, or the pill) and is its own hover target.
  public var drawsCore: Bool { hasNotch || pill }
}

/// The screen that always had an island: built-in (notched first), else the menu-bar screen (clamshell, desktop Macs).
public func homeScreen(_ screens: [ScreenInfo]) -> ScreenInfo? {
  screens.first { $0.isBuiltin && $0.notchRect != nil } ?? screens.first(where: \.isBuiltin) ?? screens.first
}

/// Per display (Settings › Displays): an island with live activities, one with nothing at rest that hover opens (pop-ups
/// still show there briefly), or none.
public enum DisplayMode: String, CaseIterable, Sendable {
  case show, hoverOnly, off
  public var title: String { switch self { case .show: "Show"; case .hoverOnly: "Only on hover"; case .off: "Off" } }
  /// A live activity (music, timer, next event) at rest: only on Show islands, and not while something fills the screen.
  public func liveActivity(quiet: Bool) -> Bool { self == .show && !quiet }

  /// The stored choice for this display, else: the home screen shows; other displays are hover-only, or off when the
  /// 1.x "Show the island on" setting was "The notch display" (`legacyAllDisplays` false).
  public static func resolve(_ s: ScreenInfo, among screens: [ScreenInfo], stored: [String: DisplayMode], legacyAllDisplays: Bool?) -> DisplayMode {
    if let m = stored[s.uuid] { return m }
    if homeScreen(screens)?.id == s.id { return .show }
    return legacyAllDisplays == false ? .off : .hoverOnly
  }
}

/// Settings › Displays › "Pop-ups appear on".
public enum PopupTarget: String, CaseIterable, Sendable {
  case activeDisplay, everyDisplay, builtInOnly
  public var title: String {
    switch self { case .activeDisplay: "The display you're using"; case .everyDisplay: "Every display with an island"; case .builtInOnly: "Built-in display only" }
  }

  public struct Island: Equatable, Sendable {
    public var frame: CGRect, isBuiltin: Bool, mode: DisplayMode
    public init(frame: CGRect, isBuiltin: Bool, mode: DisplayMode) { self.frame = frame; self.isBuiltin = isBuiltin; self.mode = mode }
  }

  /// Indices of the islands a pop-up goes to (hover-only islands take pop-ups too). When the rule finds none (the
  /// pointer is on a switched-off display, no built-in island) the first Show island does, else the first island.
  public func targets(_ islands: [Island], pointer: CGPoint) -> [Int] {
    let all = Array(islands.indices)
    let picked: [Int] = switch self {
    case .everyDisplay: all
    case .builtInOnly: all.filter { islands[$0].isBuiltin }
    case .activeDisplay: Array(all.filter { Self.contains(islands[$0].frame, pointer) }.prefix(1))
    }
    if !picked.isEmpty { return picked }
    return Array((all.first { islands[$0].mode == .show } ?? all.first).map { [$0] } ?? [])
  }

  /// Edges included: the pointer at the very top of a screen sits on its maxY.
  static func contains(_ r: CGRect, _ p: CGPoint) -> Bool { p.x >= r.minX && p.x <= r.maxX && p.y >= r.minY && p.y <= r.maxY }
}
