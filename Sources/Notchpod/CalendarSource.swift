import AppKit
import EventKit
import NotchpodCore

/// EventKit, only after the user turns Calendar on (that is when macOS asks). Event-driven: refetch on
/// `EKEventStoreChanged` and at midnight; one one-shot timer to the next moment the closed notch must change.
@MainActor final class CalendarSource {
  let app: AppModel
  var onHeadline: () -> Void = {}
  private var store: EKEventStore?
  private var observers: [NSObjectProtocol] = []
  private var nextChange: Task<Void, Never>?

  init(app: AppModel) { self.app = app }

  static var status: AppModel.Access {
    switch EKEventStore.authorizationStatus(for: .event) {
    case .fullAccess: .allowed
    case .notDetermined: .notAsked
    default: .denied
    }
  }

  func start(ask: Bool) {
    app.calendarAccess = Self.status
    switch app.calendarAccess {
    case .allowed: begin()
    case .notAsked where ask:
      let s = EKEventStore()
      store = s
      s.requestFullAccessToEvents { [weak self] granted, _ in
        Task { @MainActor in
          self?.app.calendarAccess = granted ? .allowed : .denied
          if granted { self?.begin() }
        }
      }
    default: break
    }
  }

  func stop() {
    observers.forEach { NotificationCenter.default.removeObserver($0) }; observers = []
    nextChange?.cancel(); store = nil; app.events = []
    onHeadline()
  }

  private func begin() {
    if store == nil { store = EKEventStore() }
    if observers.isEmpty {
      for name in [Notification.Name.EKEventStoreChanged, .NSCalendarDayChanged] {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
          MainActor.assumeIsolated { self?.refresh() }
        })
      }
    }
    refresh()
  }

  func refresh() {
    guard let store, app.calendarAccess == .allowed else { return }
    let cal = Calendar.current
    let month = cal.dateInterval(of: .month, for: app.selectedDay) ?? DateInterval(start: Date(), duration: 86_400 * 31)
    let from = min(month.start, cal.startOfDay(for: Date())), to = max(month.end, Date().addingTimeInterval(2 * 86_400))
    let pred = store.predicateForEvents(withStart: from, end: to, calendars: nil)
    app.events = store.events(matching: pred).map { e in
      AgendaEvent(id: e.eventIdentifier ?? UUID().uuidString, title: e.title ?? "Event", start: e.startDate, end: e.endDate,
                  allDay: e.isAllDay, colorHex: e.calendar.map { Self.hex($0.color) } ?? 0x5AC8FA)
    }
    log.info("calendar events=\(self.app.events.count, privacy: .public)")
    scheduleNext()
    onHeadline()
  }

  private func scheduleNext() {
    nextChange?.cancel()
    guard let at = Agenda.nextChange(app.events, now: Date()) else { return }
    nextChange = Task { [weak self] in
      try? await Task.sleep(for: .seconds(max(1, at.timeIntervalSinceNow)))
      guard !Task.isCancelled else { return }
      self?.app.agendaTick = Date()
      self?.scheduleNext(); self?.onHeadline()
    }
  }

  private static func hex(_ c: NSColor) -> UInt32 {
    guard let s = c.usingColorSpace(.sRGB) else { return 0x5AC8FA }
    return UInt32(s.redComponent * 255) << 16 | UInt32(s.greenComponent * 255) << 8 | UInt32(s.blueComponent * 255)
  }
}
