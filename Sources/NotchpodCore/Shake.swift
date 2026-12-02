/// Shake-to-Pocket: while files are being dragged, a quick left-right shake opens a Pocket under the pointer.
/// Fed pointer samples (x in points, t in seconds); fires once per drag. Pure, so the feel is unit-tested.
public struct ShakeDetector: Equatable, Sendable {
  public enum Sensitivity: String, CaseIterable, Sendable {
    case gentle, normal, firm
    public var title: String { switch self { case .gentle: "Gentle"; case .normal: "Normal"; case .firm: "Firm" } }
    /// (reversals needed, minimum stroke in pt)
    var rule: (reversals: Int, stroke: Double) {
      switch self { case .gentle: (2, 24); case .normal: (3, 32); case .firm: (4, 44) }
    }
  }

  public static let window = 0.7      // all reversals must happen within this many seconds
  public var sensitivity: Sensitivity
  private var anchor: Double?         // x where the current stroke started
  private var direction = 0           // -1 left, +1 right, 0 unknown
  private var reversals: [Double] = []
  private var fired = false

  public init(sensitivity: Sensitivity = .normal) { self.sensitivity = sensitivity }

  /// New drag: forget everything.
  public mutating func reset() { anchor = nil; direction = 0; reversals = []; fired = false }

  /// Returns true exactly once, when the shake is recognised.
  public mutating func feed(x: Double, t: Double) -> Bool {
    guard !fired else { return false }
    guard let a = anchor else { anchor = x; return false }
    let (need, stroke) = sensitivity.rule
    let d = x - a
    let dir = d > 0 ? 1 : -1
    if direction == 0 {
      if abs(d) >= stroke { direction = dir; anchor = x }
      return false
    }
    if dir == direction {
      anchor = x                                   // still going the same way: extend the stroke
    } else if abs(d) >= stroke {
      reversals.append(t); direction = dir; anchor = x
      reversals.removeAll { t - $0 > Self.window }
      if reversals.count >= need { fired = true; return true }
    }
    return false
  }
}
