/// Two-finger swipe over the island, built from the scroll events our own panel receives
/// (no global monitor, no Accessibility). One swipe fires at most once per gesture.
public enum Swipe: Equatable, Sendable { case down, up, left, right }

/// Which sideways swipe skips forward (Settings › Gestures). Swipes are read as finger directions, already corrected
/// for the system's natural-scrolling setting, so the choice means the same with it on or off.
public enum SwipeSongs: String, CaseIterable, Sendable {
  case natural, reversed   // natural: fingers right = next song (like pushing the track along)
  public var title: String { self == .natural ? "Natural" : "Reversed" }
  /// true: next song, false: previous, nil: not a song swipe.
  public func next(_ s: Swipe) -> Bool? {
    switch s { case .right: self == .natural; case .left: self == .reversed; default: nil }
  }
}

public struct SwipeRecognizer: Equatable, Sendable {
  public enum Phase: Equatable, Sendable { case began, changed, ended, momentum, none }

  public static let threshold: Double = 24   // points of finger travel before a trackpad swipe counts
  public static let dominance: Double = 1.5  // the main axis must beat the other by this factor

  private var dx = 0.0, dy = 0.0
  private var fired = false

  public init() {}

  /// - deltaX/deltaY: `scrollingDeltaX/Y`. - inverted: `isDirectionInvertedFromDevice` (natural scrolling).
  /// - precise: `hasPreciseScrollingDeltas` (trackpad / Magic Mouse) — false for a wheel mouse.
  public mutating func feed(deltaX: Double, deltaY: Double, phase: Phase, inverted: Bool, precise: Bool) -> Swipe? {
    // Normalise to finger direction: with natural scrolling, fingers down => deltaY > 0, but fingers right =>
    // deltaX < 0 (on a real trackpad the old mirror of the vertical rule skipped backwards).
    let fx = inverted ? -deltaX : deltaX, fy = inverted ? deltaY : -deltaY
    if !precise {
      // Wheel mouse: each notch is a discrete event; one notch is enough.
      guard phase == .none else { return nil }
      if abs(fy) >= abs(fx), fy != 0 { return fy > 0 ? .down : .up }   // wheel down (towards user) = open
      if fx != 0 { return fx > 0 ? .right : .left }
      return nil
    }
    switch phase {
    case .began: dx = 0; dy = 0; fired = false
    case .momentum: return nil            // inertia after lift-off never triggers a second action
    case .ended: dx = 0; dy = 0; fired = false; return nil
    case .changed, .none: break
    }
    dx += fx; dy += fy
    guard !fired else { return nil }
    if abs(dy) >= Self.threshold, abs(dy) >= abs(dx) * Self.dominance { fired = true; return dy > 0 ? .down : .up }
    if abs(dx) >= Self.threshold, abs(dx) >= abs(dy) * Self.dominance { fired = true; return dx > 0 ? .right : .left }
    return nil
  }
}
