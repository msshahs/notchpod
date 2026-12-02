import CoreGraphics

/// Motion tokens as plain numbers (the app maps them to Core Animation springs), plus the motion-style
/// choice. Reduce Motion or Low Power Mode always wins and turns springs into fades.
/// iPhone-style (2026-11-30): fast shape with a small overshoot, content that sharpens in place from a blur,
/// a short squash before a swap, two-step collapse from the open island, a bubble for a second activity.
public struct SpringToken: Equatable, Sendable {
  public let duration: Double, bounce: Double   // perceptual duration, as in SwiftUI's .spring(duration:bounce:)
  public init(_ duration: Double, _ bounce: Double) { self.duration = duration; self.bounce = bounce }
}

public enum MotionStyle: String, Sendable, CaseIterable { case spring, simple, off }

public enum Motion {
  public static let grow = SpringToken(0.34, 0.18)      // anything growing: open, pop-up, live activity, resize, the swap's second half
  public static let squash = SpringToken(0.10, 0)       // anticipation: the pill pulls in before a swap
  public static let collapse = SpringToken(0.28, 0)     // anything shrinking; no bounce into the hardware notch
  public static let bubble = SpringToken(0.42, 0.25)    // the second activity's bubble moving out / back in
  public static let press = SpringToken(0.24, 0)        // hover swell (measured: 0.22 s, ease-out, no overshoot)
  public static let contentStart = 0.4                  // content starts at 40 % of the shell's spring...
  public static let contentIn = 0.15                    // ...and sharpens in: fade, blur 6 → 0, scale 0.96 → 1
  public static let contentOut = 0.08                   // content fades and blurs 0 → 4 while the shell moves
  public static let swapOut = 0.10                      // a swap fades the old content first, then squashes
  public static let blurIn = 6.0, blurOut = 4.0, contentScale = 0.96
  public static let squashFactor: CGFloat = 0.78        // the pill shrinks ~22–25 % before it grows to the new width
  public static let collapseHandoff = 0.24              // two-step collapse: the sideways grow starts here
  public static let neckPinch = 0.13                    // the bubble's neck pinches off over ~4 frames at 30 fps
  public static let fade = 0.20                         // Reduce Motion / Simple replacement

  public enum Resolved: Equatable, Sendable { case spring(SpringToken), fade(Double), none }

  /// The one place that decides how a transition runs; views never check the setting themselves.
  public static func resolve(_ token: SpringToken, style: MotionStyle, reduceMotion: Bool, lowPower: Bool) -> Resolved {
    if style == .off { return .none }
    if style == .simple || reduceMotion || lowPower { return .fade(fade) }
    return .spring(token)
  }

  /// Blur, scale, squash, two-step collapse and the bubble's split: springs only (HIG: Reduce Motion = fades).
  public static func rich(style: MotionStyle, reduceMotion: Bool, lowPower: Bool) -> Bool {
    style == .spring && !reduceMotion && !lowPower
  }

  /// Which outline a step of a morph springs to.
  public enum Outline: Equatable, Sendable { case target, closed, squashed }
  public struct Step: Equatable, Sendable {
    public let outline: Outline, token: SpringToken, start: Double
    public init(_ outline: Outline, _ token: SpringToken, at start: Double = 0) { self.outline = outline; self.token = token; self.start = start }
  }

  /// The shell's steps for one change of state. `swap`: the pill's content changes (another live activity or pop-up),
  /// so the old content leaves, the pill squashes, then grows to the new width.
  public static func plan(from: IslandState, to: IslandState, swap: Bool) -> [Step] {
    let pill: Set<IslandState> = [.compact, .compactPeek, .wing]
    if to == .peek || to == .compactPeek || (from == .peek && to == .closed) || (from == .compactPeek && to == .compact) {
      return swap ? [Step(.squashed, squash, at: swapOut), Step(.target, grow, at: swapOut + squash.duration)] : [Step(.target, press)]
    }
    if from == .open && pill.contains(to) { return [Step(.closed, collapse), Step(.target, grow, at: collapseHandoff)] }
    if swap && pill.contains(from) && pill.contains(to) {
      return [Step(.squashed, squash, at: swapOut), Step(.target, grow, at: swapOut + squash.duration)]
    }
    return [Step(.target, to.rank >= from.rank ? grow : collapse)]
  }

  /// When the incoming content starts: 40 % into the last step of the shell (0 when nothing animates).
  public static func contentDelay(_ steps: [Step], _ r: Resolved) -> Double {
    switch r {
    case .spring: guard let s = steps.last else { return 0 }; return s.start + s.token.duration * contentStart
    case .fade(let d): return d * contentStart
    case .none: return 0
    }
  }
}
