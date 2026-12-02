#if DEBUG
/// Frame-timing summary for one animation (the `-measureFrames YES` debug flag): display-link
/// timestamps in, count / duration / p95 and max interval out. Pure, so the maths is unit-tested.
public struct FrameStats: Equatable, Sendable {
  public let frames: Int
  public let duration: Double   // first to last timestamp, s
  public let p95: Double        // 95th-percentile frame interval, s
  public let maxGap: Double     // longest frame interval, s

  /// nil with fewer than 2 timestamps (no interval to judge).
  public init?(timestamps t: [Double]) {
    guard t.count >= 2 else { return nil }
    let gaps = zip(t.dropFirst(), t).map { $0 - $1 }.sorted()
    frames = t.count
    duration = t[t.count - 1] - t[0]
    maxGap = gaps[gaps.count - 1]
    p95 = gaps[min(gaps.count - 1, Int((Double(gaps.count) * 0.95).rounded(.up)) - 1)]
  }

  public var fps: Double { duration > 0 ? Double(frames - 1) / duration : 0 }

  /// Acceptance rule: no interval longer than 1.5 display intervals.
  public func isSmooth(displayInterval: Double) -> Bool { maxGap <= 1.5 * displayInterval }
}
#endif
