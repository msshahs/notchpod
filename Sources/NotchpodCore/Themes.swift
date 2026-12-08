import CoreGraphics

// MARK: Catalog

/// Settings › Themes › Everyday. Classic is today's plain island and the default. The slots keep their stored names
/// (glow, clean, playful); their looks are Aurora, Graphite and Dot glyph.
public enum EverydayTheme: String, CaseIterable, Sendable, Identifiable {
  case classic, glow, clean, playful
  public var id: String { rawValue }
  public var title: String { switch self { case .classic: "Classic"; case .glow: "Aurora"; case .clean: "Graphite"; case .playful: "Dot glyph" } }
  public var caption: String {
    switch self {
    case .classic: "The plain black island"; case .glow: "Soft light from under the island in the album's colours"
    case .clean: "A machined hairline rim and a soft shadow"; case .playful: "A dot skirt that swells toward the pointer"
    }
  }
  public var available: Bool { true }
}

/// Settings › Themes › Live motion: Live keeps a festive look gently moving (twinkle, a few drifting flakes, an
/// occasional sway), Calm moves only in bursts (hover, events, the sleigh / train interval), Off only when touched.
public enum ThemeMotion: String, CaseIterable, Sendable, Identifiable {
  case live, calm, off
  public var id: String { rawValue }
  public var title: String { switch self { case .live: "Live"; case .calm: "Calm"; case .off: "Off" } }
  public var ambient: Bool { self == .live }
  public var intervals: Bool { self != .off }
}

/// Settings › Themes › Festivals. To add one (Diwali, Halloween, New Year): a case here, its looks enum, a
/// `ThemeChoice` case, and its art in the app. Nothing else changes.
public enum Festival: String, CaseIterable, Sendable, Identifiable {
  case christmas
  public var id: String { rawValue }
  public var title: String { switch self { case .christmas: "Christmas" } }
  public var choices: [ThemeChoice] { switch self { case .christmas: ChristmasLook.allCases.map(ThemeChoice.christmas) } }
  /// Months the festival is "in season" (Settings shows a badge; nothing switches by itself: themes are opt-in).
  public var season: ClosedRange<Int> { switch self { case .christmas: 12...12 } }
  public func inSeason(month: Int) -> Bool { season.contains(month) || (self == .christmas && month == 1) }
}

/// The Christmas looks. Families 1–3 have a lighter take each (a: thin snow, b: drips, c: fewest pieces).
public enum ChristmasLook: String, CaseIterable, Sendable, Identifiable {
  case complete = "A"
  case c1 = "1", c1a = "1a", c1b = "1b", c1c = "1c"
  case c2 = "2", c2a = "2a", c2b = "2b", c2c = "2c"
  case c3 = "3", c3a = "3a", c3b = "3b", c3c = "3c"
  case sleigh = "4", snowman = "5", elf = "6", jumper = "7", gingerbread = "8", train = "9"
  public var id: String { rawValue }
  public var number: String { rawValue }

  public var title: String {
    switch self {
    case .complete: "Christmas Complete"
    case .c1: "Cosy classic"; case .c1a: "Classic · light dusting"; case .c1b: "Classic · icicle drips"; case .c1c: "Classic · mini lights"
    case .c2: "Gold & green"; case .c2a: "Gold & green · slim garland"; case .c2b: "Gold & green · fairy lights"; case .c2c: "Gold & green · star"
    case .c3: "Playful"; case .c3a: "Playful · light dusting"; case .c3b: "Playful · drips"; case .c3c: "Playful · snow puffs"
    case .sleigh: "Sleigh"; case .snowman: "Snowman"; case .elf: "Elf"; case .jumper: "Knitted jumper"; case .gingerbread: "Gingerbread"; case .train: "Present train"
    }
  }
  public var caption: String {
    switch self {
    case .complete: "Santa hat, gold-wire lights, ornaments, and a sleigh that flies in and parks"
    case .c1: "Snowy edge, coloured lights, baubles"; case .c1a: "The same lights under a thin line of snow"
    case .c1b: "Thin snow cap with little icicles"; case .c1c: "Tiny bulbs, snow puffs on the corners"
    case .c2: "Pine garland, gold lights, velvet bow"; case .c2a: "Half-thick garland, two gold baubles"
    case .c2b: "No garland: a fine wire of warm lights"; case .c2c: "Corner sprigs and a swinging gold star"
    case .c3: "Santa hat, puffy snow, candy cane"; case .c3a: "Hat and cane with a thin line of snow"
    case .c3b: "Hat and cane with drips and icicles"; case .c3c: "Hat and cane, two fluffy puffs"
    case .sleigh: "A sleigh of presents parks beside the island"; case .snowman: "A snowman in a top hat peeks out"
    case .elf: "A little elf hangs from the edge"; case .jumper: "A knitted band and a yarn ball"
    case .gingerbread: "Piped icing, sweets, a gingerbread man"; case .train: "A train of presents between two snowy hills"
    }
  }
  /// What plays by itself now and then, and how often (s): one coarse timer each, paused by `BurstConditions`.
  /// `jitter`: the next interval is drawn from interval ± jitter (the sleigh comes every 10–15 min).
  public var bursts: [IntervalBurst] {
    switch self {
    case .sleigh: [.init(.sleigh, 15 * 60)]
    case .train: [.init(.lap, 10 * 60)]
    case .complete: [.init(.sleigh, 12.5 * 60, jitter: 2.5 * 60), .init(.ornaments, 20 * 60)]
    default: []
    }
  }
  public var burstInterval: Double? { bursts.first?.interval }
  /// Looks with a hat (it hangs off the notch's left corner).
  public var hasHat: Bool { [.complete, .c3, .c3a, .c3b, .c3c].contains(self) }
}

public struct IntervalBurst: Equatable, Sendable {
  public enum Kind: Sendable { case sleigh, lap, ornaments }
  public let kind: Kind, interval: Double, jitter: Double
  public init(_ kind: Kind, _ interval: Double, jitter: Double = 0) { self.kind = kind; self.interval = interval; self.jitter = jitter }
}

/// What the island wears. Stored in UserDefaults as `raw` ("classic", "christmas.1b").
public enum ThemeChoice: Hashable, Sendable, Identifiable {
  case everyday(EverydayTheme)
  case christmas(ChristmasLook)

  public static let `default` = ThemeChoice.everyday(.classic)
  public var id: String { raw }

  public var raw: String {
    switch self { case .everyday(let e): e.rawValue; case .christmas(let l): "christmas.\(l.rawValue)" }
  }
  /// Unknown (a newer version's theme), empty or not-yet-available values fall back to Classic.
  public init(raw: String?) {
    guard let raw, !raw.isEmpty else { self = .default; return }
    if let e = EverydayTheme(rawValue: raw), e.available { self = .everyday(e); return }
    let parts = raw.split(separator: ".", maxSplits: 1).map(String.init)
    if parts.count == 2, parts[0] == Festival.christmas.rawValue, let l = ChristmasLook(rawValue: parts[1]) { self = .christmas(l); return }
    self = .default
  }

  /// Classic draws nothing extra: no decoration window, no timer, no memory.
  public var decorated: Bool { self != .default }
  public var burstInterval: Double? { if case .christmas(let l) = self { l.burstInterval } else { nil } }
  public var bursts: [IntervalBurst] { if case .christmas(let l) = self { l.bursts } else { [] } }
  /// Festive looks get the ambient "Live" motion; everyday looks stay still at rest.
  public var festive: Bool { if case .christmas = self { true } else { false } }
  public var title: String { switch self { case .everyday(let e): e.title; case .christmas(let l): l.title } }
}

// MARK: Interval bursts

/// When a look may move by itself. Any of these pauses the interval timer (and every burst).
public struct BurstConditions: Equatable, Sendable {
  public var displayAsleep = false, fullScreen = false, lowPower = false, reduceMotion = false, hidden = false, locked = false
  public init(displayAsleep: Bool = false, fullScreen: Bool = false, lowPower: Bool = false, reduceMotion: Bool = false, hidden: Bool = false,
              locked: Bool = false) {
    self.displayAsleep = displayAsleep; self.fullScreen = fullScreen; self.lowPower = lowPower; self.reduceMotion = reduceMotion; self.hidden = hidden
    self.locked = locked
  }
  public var allowsMotion: Bool { !(displayAsleep || fullScreen || lowPower || reduceMotion || hidden || locked) }
}

/// One coarse one-shot timer for looks that play now and then (the train's lap, the sleigh's fly-in). The app sleeps
/// until `due` and calls `fire`; `due` is nil while paused, so nothing at all runs then. Resuming starts a fresh full
/// interval: no catch-up burst the moment the display wakes or full screen ends.
public struct IntervalSchedule: Equatable, Sendable {
  public let interval: Double
  public private(set) var due: Double?

  public init(interval: Double) { self.interval = max(1, interval) }

  public mutating func update(_ c: BurstConditions, now: Double) {
    if !c.allowsMotion { due = nil } else if due == nil { due = now + interval }
  }

  /// The timer went off: true = play the burst now. Always re-arms (or stays paused).
  public mutating func fire(now: Double, _ c: BurstConditions) -> Bool {
    guard c.allowsMotion else { due = nil; return false }
    guard let d = due, now >= d - 0.5 else { update(c, now: now); return false }   // early wake-up: keep the old due
    due = now + interval
    return true
  }

  /// An event burst just played (timer done, a device connected): the next interval counts from now, so two bursts
  /// never come back to back.
  public mutating func played(now: Double) { if due != nil { due = now + interval } }

  /// Another burst just played: this one waits at least `gap` s (the sleigh and the ornaments never share a minute).
  public mutating func keepClear(of now: Double, gap: Double) { if let d = due, d < now + gap { due = now + gap } }
}

// MARK: Decoration geometry

/// Island-local coordinates for decorations: x from the island's centre, y down from the top of the screen.
/// These follow `islandPath` exactly (same radius clamping), so pieces sit on the drawn edge in every state.
public enum DecorGeometry {
  static func radii(_ s: ShapeSize) -> (t: CGFloat, b: CGFloat) {
    let t = max(0, min(s.topRadius, s.width / 4))
    return (t, max(0, min(s.bottomRadius, s.height - t, (s.width - 2 * t) / 2)))
  }
  /// Half the width of the body below the ears (where the side edge runs).
  public static func halfWidth(_ s: ShapeSize) -> CGFloat { s.width / 2 - radii(s).t }

  /// The lower edge's y at `x`, or nil beside the island.
  public static func edgeY(_ s: ShapeSize, _ x: CGFloat) -> CGFloat? {
    let (_, b) = radii(s), half = halfWidth(s), dx = abs(x)
    guard dx <= half else { return nil }
    let flat = half - b
    return dx <= flat ? s.height : s.height - b + (max(0, b * b - (dx - flat) * (dx - flat))).squareRoot()
  }

  public struct EdgePoint: Equatable, Sendable {
    public var x, y, angle, u: CGFloat   // u: arc length from the centre (negative on the left)
    public var radius: CGFloat           // 0 on the flat part
  }
  /// Points along the lower edge by arc length, up each corner until it turns `maxAngle` toward vertical.
  public static func edgeWalk(_ s: ShapeSize, step: CGFloat, maxAngle: CGFloat = 1.15) -> [EdgePoint] {
    let half = halfWidth(s), b = max(0.01, radii(s).b), flat = half - b
    let n = max(1, Int((b * maxAngle / step).rounded(.up)))
    var out: [EdgePoint] = []
    for i in stride(from: n, to: 0, by: -1) {
      let a = maxAngle * CGFloat(i) / CGFloat(n)
      out.append(.init(x: -flat - b * sin(a), y: s.height - b + b * cos(a), angle: a, u: -flat - b * a, radius: b))
    }
    var x = -flat
    while x < flat { out.append(.init(x: x, y: s.height, angle: 0, u: x, radius: 0)); x += step }
    for i in 0...n {
      let a = maxAngle * CGFloat(i) / CGFloat(n)
      out.append(.init(x: flat + b * sin(a), y: s.height - b + b * cos(a), angle: -a, u: flat + b * a, radius: b))
    }
    return out
  }
}

/// Named spots decorations land on or park at, recomputed for every shape (closed, pop-up, open; notch or not).
public enum DecorAnchor: Equatable, Sendable {
  public enum Side: Sendable { case left, right }
  /// On the lower edge, `u` from -1 (left end of the body) to 1 (right end).
  case edge(CGFloat)
  /// The rightmost / leftmost spot beside the island, just below the menu bar so it never covers status items.
  case beside(Side, gap: CGFloat)
  /// The bottom corner's middle.
  case corner(Side)

  public func point(in s: ShapeSize, menuBar: CGFloat) -> CGPoint {
    let half = DecorGeometry.halfWidth(s)
    switch self {
    case .edge(let u):
      let x = max(-1, min(1, u)) * half
      return CGPoint(x: x, y: DecorGeometry.edgeY(s, x) ?? s.height)
    case .beside(let side, let gap):
      let x = s.width / 2 + gap
      return CGPoint(x: side == .right ? x : -x, y: max(s.height, menuBar))
    case .corner(let side):
      let b = DecorGeometry.radii(s).b, a: CGFloat = .pi / 4
      let x = half - b + b * sin(a)
      return CGPoint(x: side == .right ? x : -x, y: s.height - b + b * cos(a))
    }
  }
}

/// At rest nothing may cover menu titles, status icons or the clock: over the menu bar a decoration stays inside the
/// island's own top span (the notch, or the open island's width), or drops below the menu bar. The hat (the user asked
/// for it on the notch's left corner, as designed) and a sleigh parked in a measured empty gap are the exceptions.
public enum MenuBarSafety {
  /// How far to move a piece (island-local, y-down) so it clears the menu bar beside the island.
  public static func fit(_ r: CGRect, menuBar: CGFloat, half: CGFloat) -> CGVector {
    guard r.minY < menuBar, r.maxY > 0, r.minX < -half || r.maxX > half else { return .zero }
    return CGVector(dx: 0, dy: menuBar - r.minY)
  }
  /// What decorations may draw: the island's top span over the menu bar, everything below it, plus `extra` rects.
  public static func allowed(width: CGFloat, height: CGFloat, menuBar: CGFloat, half: CGFloat, extra: [CGRect] = []) -> [CGRect] {
    [CGRect(x: -half, y: 0, width: 2 * half, height: menuBar), CGRect(x: -width / 2, y: menuBar, width: width, height: max(0, height - menuBar))] + extra
  }
}

// MARK: Following the island (open, close, pop-ups)

/// Decorations move with the island as it morphs: each group of pieces is tied to one spot of the shape and moves by
/// that spot's offset, on the island's own spring. Halves split at the centre, so a strip unrolls as the island widens.
public enum DecorGroup: CaseIterable, Sendable {
  case left, right, centre, hat, park
  /// The spot this group is tied to (island-local, y-down).
  public func anchor(_ s: ShapeSize, menuBar: CGFloat, statusLeft: CGFloat? = nil, notch: Bool = true) -> CGPoint {
    let half = DecorGeometry.halfWidth(s)
    switch self {
    case .left: return CGPoint(x: -half, y: s.height)
    case .right: return CGPoint(x: half, y: s.height)
    case .centre: return CGPoint(x: 0, y: s.height)
    case .hat: return HatSpot.point(s, notch: notch)
    case .park: return SleighPark.spot(s, menuBar: menuBar, statusLeft: statusLeft, notch: notch).point
    }
  }
  /// Overlap past the centre for split strips: a half stays seamless while the island grows by up to 2 × this.
  public static let overlap: CGFloat = 44
}

/// When a look repaints its pictures (`built`: the shape they are painted for). Pieces only ride their group's offset,
/// so pictures painted for another size clip at the centre line or slide behind the island (closing from open on a
/// pill showed two trees and a star): a resting shape that isn't close to `built`, or one far bigger, repaints before
/// the morph, so what rides the spring is already the target's. The hover swell rides on the resting pictures.
public enum DecorRepaint {
  public static func close(_ a: ShapeSize, _ b: ShapeSize?) -> Bool {
    guard let b else { return false }
    return abs(a.width - b.width) <= 40 && abs(a.height - b.height) <= 2 && a.bottomRadius == b.bottomRadius
  }
  public static func before(_ state: IslandState, _ s: ShapeSize, built b: ShapeSize?) -> Bool {
    guard s.width > 0 else { return false }   // Only on hover at rest: nothing is drawn, nothing to paint for
    guard let b else { return true }
    if s.width > b.width + 1.6 * DecorGroup.overlap || s.height > b.height + 60 { return true }
    return state != .peek && state != .compactPeek && !close(s, b)
  }
}

/// The Santa hat hangs off the island's outer top-left corner, over the menu bar beside it (the design), in every
/// state it shows in, so it never covers the island's own content (the open header, a live activity). On a wide,
/// short shape (a live activity, a pop-up) it tucks away.
public enum HatSpot {
  public static let scale: CGFloat = 0.95
  // A fixed gap from the island's side edge in every state (tied to the full width it drifted away when the open
  // island's ears grew). Beside a hardware notch the camera housing hides what's close, so the hat keeps 11 pt; on a
  // drawn island (`notch` false) the fur band (±4.5 pt round the anchor) just touches the side edge.
  public static func point(_ s: ShapeSize, notch: Bool = true) -> CGPoint {
    CGPoint(x: -DecorGeometry.halfWidth(s) - (notch ? 11 : 4.5 * scale), y: 0)
  }
  public static func visible(_ s: ShapeSize) -> Bool { s.height > 60 || s.width <= 240 }
}

/// Where Christmas Complete's sleigh parks: right beside the island. In the menu bar only when the empty gap up to the
/// first status icon (measured from window frames) is wider than the sleigh plus a margin and the island is short;
/// otherwise just under the menu-bar line, on a small cloud.
public enum SleighPark {
  public static let scale: CGFloat = 0.86, width: CGFloat = 62
  public static func spot(_ s: ShapeSize, menuBar: CGFloat, statusLeft: CGFloat?, notch: Bool = true) -> (point: CGPoint, inMenuBar: Bool) {
    let x = DecorGeometry.halfWidth(s) + (notch ? 10 : 4)   // from the side edge, open or closed; tighter without a camera housing
    if s.height < 40, let left = statusLeft, x + width * scale + 6 <= left { return (CGPoint(x: x, y: menuBar - 5), true) }
    return (CGPoint(x: x, y: menuBar + 25), false)
  }
  /// The left edge of the first status-bar window right of the notch (island-local x), from window frames only.
  /// `windows`: (window level, frame in top-left screen coordinates) as CGWindowList reports them.
  public static func statusLeft(windows: [(layer: Int, frame: CGRect)], screen: CGRect, notchMidX: CGFloat, notchRight: CGFloat) -> CGFloat? {
    let xs = windows.filter { $0.layer == 25 && $0.frame.minY <= screen.minY + 2 && $0.frame.minX >= notchRight - 1 && $0.frame.minX < screen.maxX && $0.frame.width < 400 }
      .map(\.frame.minX)
    return xs.min().map { $0 - notchMidX }
  }
}

/// Christmas Complete's sleigh always swoops in; about 1 flight in 5 Santa drops a present on the way.
public enum SleighFlight {
  public static func dropsPresent() -> Bool { Double.random(in: 0..<1) < 0.2 }
}

/// Snow swept off the edge by the pointer: gaps that close again by themselves (`heal` s).
public struct SnowSweep: Equatable, Sendable {
  public struct Hole: Equatable, Sendable { public var x, width: CGFloat; public var t0: Double }
  public let heal: Double
  public private(set) var holes: [Hole] = []
  public init(heal: Double = 12) { self.heal = heal }
  public func width(_ h: Hole, at now: Double) -> CGFloat { h.width * CGFloat(max(0, 1 - (now - h.t0) / heal)) }
  /// A sweep from `from` to `x` (the pointer's last spot and this one): the dents along the way join into one soft
  /// trough, in pieces no wider than a hand's sweep.
  public mutating func sweep(x: CGFloat, from: CGFloat? = nil, now: Double) {
    holes = holes.compactMap { var h = $0; h.width = width(h, at: now); h.t0 = now; return h.width > 0.5 ? h : nil }
    let lo = min(from ?? x, x) - 5, hi = max(from ?? x, x) + 5
    var a = lo
    while a < hi {
      let b = min(hi, a + 30)
      if let i = holes.firstIndex(where: { $0.x - $0.width / 2 - 2 < b && a < $0.x + $0.width / 2 + 2 }) {
        let h = holes[i], l = min(h.x - h.width / 2, a), r = max(h.x + h.width / 2, b)
        if r - l <= 34 { holes[i] = Hole(x: (l + r) / 2, width: r - l, t0: now) } else { holes.append(Hole(x: (a + b) / 2, width: b - a, t0: now)) }
      } else {
        holes.append(Hole(x: (a + b) / 2, width: max(10, b - a), t0: now))
      }
      a = b
    }
  }
  /// When every gap has closed.
  public var healedAt: Double? { holes.map { $0.t0 + heal }.max() }
}

/// The train's position along its loop, `p` in laps (whole numbers = parked), simulated ahead of time with the design's
/// physics (accelerate, cruise, brake into the park spot) and played as one keyframe animation: no per-frame app work.
public struct TrainRun: Equatable, Sendable {
  public static let dt = 1.0 / 30
  public private(set) var t0 = 0.0
  public private(set) var samples: [Double] = [0]
  public init() {}
  public var end: Double { t0 + Double(samples.count - 1) * Self.dt }
  public func phase(_ t: Double) -> Double {
    let f = (t - t0) / Self.dt
    guard f > 0 else { return samples[0] }
    let i = Int(f); guard i + 1 < samples.count else { return samples[samples.count - 1] }
    return samples[i] + (samples[i + 1] - samples[i]) * (f - Double(i))
  }
  /// Laps per second at `t`.
  public func speed(_ t: Double) -> Double { (phase(t + Self.dt) - phase(t)) / Self.dt }
  /// From where it is at `now` toward `stopAt` laps (a lap is `lap` pt), at most `horizon` s ahead.
  public mutating func plan(now: Double, stopAt: Double, lap: Double, vmax: Double = 28, acc: Double = 26, horizon: Double = 60) {
    var p = phase(now), v = speed(now) * lap, out = [p]
    let target = max(p, stopAt)
    while Double(out.count) * Self.dt < horizon {
      let rem = (target - p) * lap
      if rem <= 0.02 { p = target; out[out.count - 1] = p; break }
      v = min(v + acc * Self.dt, vmax, (2 * acc * rem).squareRoot() + 0.5)
      p = min(target, p + v * Self.dt / lap)
      out.append(p)
    }
    t0 = now; samples = out
  }
}

public extension PopupKind {
  /// Pop-ups that make a theme play (a timer finished, a device connected), once the island is back at rest.
  var themeEvent: Bool { self == .timerDone || self == .bluetooth || self == .accessories }
}
