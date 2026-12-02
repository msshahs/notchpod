// MARK: Camera mirror: shown or hidden when the island opens

/// What the Mirror card does when the island opens. The card's Show / Hide button is remembered as the last choice
/// (across opens and launches); `last` follows it, `show` and `hide` ignore it. The camera never runs while the
/// island is closed or the card is hidden.
public enum MirrorStart: String, CaseIterable, Sendable {
  case last, show, hide
  public var title: String { switch self { case .last: "Last used"; case .show: "Show"; case .hide: "Hide" } }
  /// Whether the card shows the camera when the island opens. `lastShown` starts true: shown until the user hides it.
  public func shownOnOpen(lastShown: Bool) -> Bool { self == .show || (self == .last && lastShown) }
  public static func cameraRuns(open: Bool, shown: Bool) -> Bool { open && shown }
}
