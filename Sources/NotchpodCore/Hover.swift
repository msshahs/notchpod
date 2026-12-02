/// Hover / click / swipe → island state. Pure: the app feeds tracking-area events and fires the
/// single one-shot delay this returns (a cancellable Task). No polling, no repeating timers.
public struct HoverMachine: Equatable, Sendable {
  public enum Event: Equatable, Sendable {
    case enter, exit, click, swipeOpen, swipeClose
    case delayFired(Int)   // token of the delay that fired; stale tokens are ignored
  }
  public struct Delay: Equatable, Sendable { public let seconds: Double; public let token: Int }

  public static let peekDwell = 0.08    // rest before the swell (catches pass-bys to the menu bar)
  public static let openDwell = 0.28    // the swell lands, then it opens (Atoll: swell start -> open start 0.29 s)
  public static let closeGrace = 0.30   // after the pointer leaves; re-entering cancels it

  public private(set) var state: IslandState = .closed
  public private(set) var inside = false
  public var openOnHover = true         // false = "Open on: Click"
  private var token = 0
  private var pending: Pending = .none
  private enum Pending: Equatable { case none, peek, open, close }

  public init(openOnHover: Bool = true) { self.openOnHover = openOnHover }

  /// Returns the delay to schedule (replacing any earlier one), or nil to cancel/none.
  public mutating func handle(_ e: Event) -> Delay? {
    switch e {
    case .enter:
      inside = true
      if state == .open { return cancel() }                   // back inside: cancel the close grace
      if openOnHover, state != .peek { return schedule(.peek, Self.peekDwell) }
      return cancel()
    case .exit:
      inside = false
      switch state {
      case .open: return schedule(.close, Self.closeGrace)
      case .peek: state = .closed; return cancel()
      default: return cancel()
      }
    case .click, .swipeOpen:
      state = .open; return cancel()
    case .swipeClose:
      guard state == .open || state == .peek else { return nil }
      state = .closed; return cancel()
    case .delayFired(let t):
      guard t == token else { return nil }
      let p = pending; pending = .none
      switch p {
      case .peek where inside && state != .open:
        state = .peek; return schedule(.open, Self.openDwell)
      case .open where inside && state == .peek:
        state = .open
      case .close where !inside && state == .open:
        state = .closed
      default: break
      }
      return nil
    }
  }

  /// Forced close (sleep, lock, self-heal rebuild).
  public mutating func reset() { state = .closed; inside = false; _ = cancel() }

  private mutating func schedule(_ p: Pending, _ s: Double) -> Delay {
    token += 1; pending = p; return Delay(seconds: s, token: token)
  }
  private mutating func cancel() -> Delay? { token += 1; pending = .none; return nil }
}
