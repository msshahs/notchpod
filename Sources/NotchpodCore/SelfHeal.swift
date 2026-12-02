import CoreGraphics

/// Self-heal: notch apps "vanish after sleep" because their panel outlives the screen it was
/// built for. We rebuild on every event that can invalidate it, debounced, then re-check once.
/// Event-driven only: the "health check" is one one-shot re-check after each rebuild, not a 1 s poll.
public enum SelfHeal {
  public enum Trigger: String, Sendable, CaseIterable {
    case didWake, screensDidWake, unlocked, sessionActive, screenParametersChanged   // may invalidate panels
    case willSleep, screensDidSleep, locked, sessionResigned                         // user can't see us
    case spaceChanged
  }
  public enum Response: Equatable, Sendable {
    /// Tear down and rebuild every panel after `debounce` s (a newer trigger restarts it),
    /// then verify once more after `recheck` s (screen geometry settles late after wake).
    case rebuild(debounce: Double, recheck: Double)
    /// Close the island and drop transient work (wings, delays). Panels stay; nothing is drawn.
    case pause
    case ignore
  }

  public static func response(to t: Trigger) -> Response {
    switch t {
    case .didWake, .screensDidWake, .unlocked, .sessionActive, .screenParametersChanged:
      return .rebuild(debounce: 0.3, recheck: 1.0)
    case .willSleep, .screensDidSleep, .locked, .sessionResigned:
      return .pause
    case .spaceChanged:
      return .ignore   // full screen is handled by leaving out .fullScreenAuxiliary, not by watching Spaces
    }
  }

  /// What one live panel looks like right now.
  public struct PanelStatus: Equatable, Sendable {
    public var displayID: UInt32, frame: CGRect, isVisible: Bool
    public init(displayID: UInt32, frame: CGRect, isVisible: Bool) { self.displayID = displayID; self.frame = frame; self.isVisible = isVisible }
  }

  /// True when the panels no longer match the screens we should be on: a display came or went,
  /// a panel was ordered out (WindowServer drops windows on some wakes), or its frame is stale.
  public static func needsRebuild(expected: [IslandLayout], closedPanels actual: [PanelStatus]) -> Bool {
    guard expected.count == actual.count else { return true }
    for layout in expected {
      guard let p = actual.first(where: { $0.displayID == layout.screen.id }) else { return true }
      if !p.isVisible || p.frame != layout.panelFrame { return true }
    }
    return false
  }
}
