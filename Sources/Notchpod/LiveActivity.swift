import Foundation

/// Seam for publishing Notchpod's timer as a Live Activity on macOS 27.3+ (it then shows in Apple's
/// menu-bar pills and Dynamic Island). The macOS 27.2 SDK on the build Mac marks ActivityKit `unavailable` on macOS,
/// so this build uses the no-op below. When the SDK has it: add a widget extension (`ActivityConfiguration`), an
/// `ActivityAttributes` type with the end date, and a publisher that calls `Activity.request/update/end` inside
/// `if #available(macOS 27.3, *)`, then return it from `make()`. Nothing else in the app changes.
@MainActor protocol TimerActivityPublisher {
  func running(endsAt: Date, total: Double)
  func paused(remaining: Double, total: Double)
  func ended()
}

@MainActor enum LiveActivities {
  static func make() -> TimerActivityPublisher { NoLiveActivity() }
}

private struct NoLiveActivity: TimerActivityPublisher {
  func running(endsAt: Date, total: Double) {}
  func paused(remaining: Double, total: Double) {}
  func ended() {}
}
