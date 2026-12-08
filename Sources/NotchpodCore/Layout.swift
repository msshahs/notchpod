import CoreGraphics

/// What the open island can show. The user picks up to five and drags them into order (Settings › Layout).
public enum WidgetKind: String, CaseIterable, Sendable, Identifiable {
  case music, shelf, calendar, timer, clipboard
  case agents, downloads, notes, mirror
  case calculator   // new kinds go last: raw values and the order of allCases stay stable
  public var id: String { rawValue }

  public var title: String {
    switch self {
    case .music: "Music"; case .shelf: "Shelf"; case .calendar: "Calendar"; case .timer: "Timer"; case .clipboard: "Clipboard"
    case .agents: "AI Agents"; case .downloads: "Downloads"; case .notes: "Notes"; case .mirror: "Mirror"; case .calculator: "Calculator"
    }
  }
  public var symbol: String {
    switch self {
    case .music: "music.note"; case .shelf: "tray.full.fill"; case .calendar: "calendar"
    case .timer: "timer"; case .clipboard: "doc.on.clipboard.fill"
    case .agents: "sparkles"; case .downloads: "arrow.down.circle.fill"; case .notes: "note.text"; case .mirror: "camera.fill"
    case .calculator: "plus.forwardslash.minus"
    }
  }
  /// Natural width of the widget's card at Standard size (pt), in a row with others. Heights are shared (the row).
  public var width: CGFloat {
    switch self {
    case .music: 260; case .shelf: 220; case .calendar: 300; case .timer: 170; case .clipboard: 230
    case .agents: 330; case .downloads: 240; case .notes: 240; case .mirror: 200; case .calculator: 180
    }
  }
  /// Width when it is the only widget: it fills the island (NotchNook-style full player / full calendar).
  public var soloWidth: CGFloat {
    switch self {
    case .music: 540; case .calendar: 480; case .shelf, .clipboard: 460; case .timer: 400
    case .agents: 540; case .downloads: 440; case .notes: 460; case .mirror: 400; case .calculator: 400
    }
  }
}

/// The ordered widgets of the open island. Never empty, never more than `limit`, no duplicates.
public struct WidgetLayout: Equatable, Sendable {
  public static let limit = 5
  public static let standard = WidgetLayout([.music, .shelf, .calendar])
  public private(set) var widgets: [WidgetKind]

  public init(_ widgets: [WidgetKind]) {
    var seen = Set<WidgetKind>()
    let w = widgets.filter { seen.insert($0).inserted }.prefix(Self.limit)
    self.widgets = w.isEmpty ? [.music] : Array(w)
  }

  /// Stored as "music,shelf,calendar". Unknown names (from a newer version) are dropped.
  public init(raw: String?) {
    guard let raw, !raw.isEmpty else { self = .standard; return }
    self.init(raw.split(separator: ",").compactMap { WidgetKind(rawValue: String($0)) })
  }
  public var raw: String { widgets.map(\.rawValue).joined(separator: ",") }

  public var canAdd: Bool { widgets.count < Self.limit }
  public var available: [WidgetKind] { WidgetKind.allCases.filter { !widgets.contains($0) } }
  public func contains(_ k: WidgetKind) -> Bool { widgets.contains(k) }

  public mutating func add(_ k: WidgetKind) { guard canAdd, !contains(k) else { return }; widgets.append(k) }
  /// The last widget stays: an empty island would open to nothing.
  public mutating func remove(_ k: WidgetKind) { guard widgets.count > 1 else { return }; widgets.removeAll { $0 == k } }
  /// Moves `k` to `index` (clamped), as a drag-reorder does.
  public mutating func move(_ k: WidgetKind, to index: Int) {
    guard let from = widgets.firstIndex(of: k) else { return }
    widgets.remove(at: from)
    widgets.insert(k, at: max(0, min(index, widgets.count)))
  }
}

/// The open island's size choice. Scales the widget row; the closed notch never changes (it is the hardware).
public enum IslandSize: String, CaseIterable, Sendable {
  case compact, standard, large
  public var title: String { switch self { case .compact: "Compact"; case .standard: "Standard"; case .large: "Large" } }
  public var scale: CGFloat { switch self { case .compact: 0.9; case .standard: 1; case .large: 1.12 } }

  /// One gap G everywhere: between cards, between the island's drawn side edges and the outer cards, below the cards
  /// and between the notch row and the cards. The island's bottom corners are concentric with
  /// the cards' (`openBottomRadius = cardRadius + pad`).
  public static let gap: CGFloat = 12, pad: CGFloat = 12, rowHeight: CGFloat = 150, cardRadius: CGFloat = 18
  public static let topGap: CGFloat = gap, minWidth: CGFloat = 440
  /// The open island's concave top "ears": the outline's straight sides start this far in from its frame
  /// (`islandPath`), so the drawn edge is `ear` inside the shape rect. Cards are measured from the drawn edge.
  /// (Forgetting this put the outer cards 2 pt under the edge on the real screen.)
  public static let ear: CGFloat = 14
  public static var openBottomRadius: CGFloat { cardRadius + pad }

  private func natural(_ layout: WidgetLayout) -> [CGFloat] {
    layout.widgets.count == 1 ? [layout.widgets[0].soloWidth * scale] : layout.widgets.map { $0.width * scale }
  }

  /// Open size: the notch row on top, then one row of widget cards with `pad` around (inside the ears). Never wider
  /// than `maxWidth` (the screen minus a margin); the cards shrink to fit instead.
  public func openSize(for layout: WidgetLayout, notchHeight: CGFloat, maxWidth: CGFloat = .greatestFiniteMagnitude) -> CGSize {
    let n = natural(layout)
    let w = n.reduce(0, +) + CGFloat(n.count - 1) * Self.gap + 2 * (Self.pad + Self.ear)
    return CGSize(width: min(max(w.rounded(), Self.minWidth), max(maxWidth.rounded(), Self.minWidth)),
                  height: (notchHeight + Self.topGap + Self.rowHeight * scale + Self.pad).rounded())
  }

  /// Where each widget card sits inside an open island shape `islandWidth` wide (y-down, origin at the shape rect's
  /// top-left, ears included). The cards fill the drawn width between the side paddings, sharing it in proportion to
  /// their natural widths: one widget fills the island, five never run off it. All cards share one height and top.
  public func cardFrames(for layout: WidgetLayout, notchHeight: CGFloat, islandWidth: CGFloat) -> [CGRect] {
    let n = natural(layout), total = n.reduce(0, +), side = Self.ear + Self.pad
    let inner = islandWidth - 2 * side - CGFloat(n.count - 1) * Self.gap
    let y = notchHeight + Self.topGap, h = (Self.rowHeight * scale).rounded()
    var x = side
    return n.enumerated().map { i, w in
      let width = i == n.count - 1 ? islandWidth - side - x : (inner * w / total).rounded()
      defer { x += width + Self.gap }
      return CGRect(x: x, y: y, width: width, height: h)
    }
  }
}

// MARK: Small preference enums (stored as raw strings in UserDefaults)

public enum Look: String, CaseIterable, Sendable { case black, glass }
public enum OpenTrigger: String, CaseIterable, Sendable { case hover, click }
/// What the closed notch shows at rest. `auto`: a running timer, then music while playing, then an event soon.
public enum IdleView: String, CaseIterable, Sendable {
  case auto, music, calendar, nothing
  public var title: String { switch self { case .auto: "Automatic"; case .music: "Music"; case .calendar: "Next event"; case .nothing: "Nothing" } }
}
public enum Accent: String, CaseIterable, Sendable {
  case champagne, sky, violet, pink, orange, white
  public var hex: UInt32 {
    switch self {
    case .champagne: 0xF4B860; case .sky: 0x5AC8FA; case .violet: 0xA78BFA; case .pink: 0xFF6FAE; case .orange: 0xFF9F43; case .white: 0xF2F2F7
    }
  }
}
