import AppKit
import NotchpodCore

#if DEBUG

/// Debug only (`-measureFrames YES`): while one animation runs, records display-link frames and the shape's
/// on-screen bounds, then logs frame count, duration, fps, p95 and max interval, the trigger-to-first-frame
/// latency and how long the shape kept moving (> 0.5 pt from its target). Off by default: no display link at idle.
@MainActor final class FrameMeter: NSObject {
  static let enabled = UserDefaults.standard.bool(forKey: "measureFrames")
  private var link: CADisplayLink?
  private var stamps: [Double] = []
  private var label = ""
  private var start = 0.0, end = 0.0, first = 0.0, lastMoving = 0.0
  private var target = CGRect.zero
  private var presented: () -> CGRect? = { nil }

  /// Measures `label` for `seconds` from now. A new call finishes (and logs) the running one first.
  func begin(_ label: String, on view: NSView, for seconds: Double, target: CGRect, presented: @escaping () -> CGRect?) {
    guard Self.enabled else { return }
    finish()
    self.label = label; self.target = target; self.presented = presented
    start = CACurrentMediaTime(); end = start + seconds; stamps = []; first = 0; lastMoving = start
    let l = view.displayLink(target: self, selector: #selector(tick(_:)))
    l.preferredFrameRateRange = IslandRootView.rate   // the same rate the animations ask for, no more
    l.add(to: .main, forMode: .common)
    link = l
  }

  @objc private func tick(_ l: CADisplayLink) {
    if first == 0 { first = l.targetTimestamp }
    stamps.append(l.targetTimestamp)
    if let b = presented(), max(abs(b.minX - target.minX), abs(b.maxX - target.maxX), abs(b.minY - target.minY), abs(b.maxY - target.maxY)) > 0.5 {
      lastMoving = l.targetTimestamp
    }
    if l.timestamp >= end { finish() }
  }

  private func finish() {
    guard let l = link else { return }
    l.invalidate(); link = nil
    let interval = l.duration > 0 ? l.duration : 1.0 / 120
    guard let s = FrameStats(timestamps: stamps) else { return }
    let ms = { (x: Double) in String(format: "%.1f", x * 1000) }
    let maxAt = zip(stamps.dropFirst(), stamps).max { $0.0 - $0.1 < $1.0 - $1.1 }.map { $0.1 - start } ?? 0
    log.info("""
      frames \(self.label, privacy: .public): n=\(s.frames, privacy: .public) dur=\(ms(s.duration), privacy: .public)ms \
      fps=\(String(format: "%.0f", s.fps), privacy: .public) p95=\(ms(s.p95), privacy: .public)ms max=\(ms(s.maxGap), privacy: .public)ms@\(ms(maxAt), privacy: .public) \
      display=\(ms(interval), privacy: .public)ms smooth=\(s.isSmooth(displayInterval: interval), privacy: .public) \
      first-frame=\(ms(self.first - self.start), privacy: .public)ms moving=\(ms(self.lastMoving - self.start), privacy: .public)ms
      """)
  }
}
#endif
