import Foundation

// MARK: Calendar formatting (EventKit stays in the app; these are plain values)

public struct AgendaEvent: Equatable, Sendable, Identifiable {
  public var id: String
  public var title: String
  public var start: Date, end: Date
  public var allDay: Bool
  public var colorHex: UInt32
  public init(id: String, title: String, start: Date, end: Date, allDay: Bool, colorHex: UInt32 = 0x5AC8FA) {
    self.id = id; self.title = title; self.start = start; self.end = end; self.allDay = allDay; self.colorHex = colorHex
  }
}

public enum Agenda {
  /// How soon an event must start to show in the closed notch.
  public static let soon: Double = 60 * 60

  /// The event the closed notch shows: one in progress (timed), else the next timed one starting within `soon`.
  public static func headline(_ events: [AgendaEvent], now: Date) -> AgendaEvent? {
    let timed = events.filter { !$0.allDay && $0.end > now }.sorted { $0.start < $1.start }
    if let current = timed.first(where: { $0.start <= now }) { return current }
    return timed.first { $0.start.timeIntervalSince(now) <= soon }
  }

  /// The next moment the headline can change (an event starts, ends or enters the `soon` window): one one-shot
  /// timer to that instant instead of a minute-by-minute tick.
  public static func nextChange(_ events: [AgendaEvent], now: Date) -> Date? {
    events.filter { !$0.allDay }.flatMap { [$0.start.addingTimeInterval(-soon), $0.start, $0.end] }.filter { $0 > now }.min()
  }

  /// "Now · until 11:00", "10:30", "Tomorrow 9:00", "All day".
  public static func timeLabel(_ e: AgendaEvent, now: Date, calendar: Calendar = .current) -> String {
    if e.allDay { return "All day" }
    let f = DateFormatter(); f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = calendar.locale ?? .current
    f.setLocalizedDateFormatFromTemplate("jmm")
    if e.start <= now && e.end > now { return "Now · until \(f.string(from: e.end))" }
    if calendar.isDate(e.start, inSameDayAs: now) { return f.string(from: e.start) }
    if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(e.start, inSameDayAs: tomorrow) {
      return "Tomorrow \(f.string(from: e.start))"
    }
    f.setLocalizedDateFormatFromTemplate("EEEjmm")
    return f.string(from: e.start)
  }

  /// Short value for the compact notch (a 38 pt wing): "Now" or the start time without AM/PM ("10:30").
  public static func compactLabel(_ e: AgendaEvent, now: Date, calendar: Calendar = .current) -> String {
    if e.start <= now { return "Now" }
    let f = DateFormatter(); f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = calendar.locale ?? .current
    f.setLocalizedDateFormatFromTemplate("jmm")
    f.dateFormat = f.dateFormat.replacingOccurrences(of: "a", with: "").trimmingCharacters(in: .whitespaces)
    return f.string(from: e.start)
  }

  /// Events touching the day that contains `day`, all-day first, then by start.
  public static func events(on day: Date, in all: [AgendaEvent], calendar: Calendar = .current) -> [AgendaEvent] {
    let start = calendar.startOfDay(for: day)
    guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return [] }
    return all.filter { $0.start < end && $0.end > start }
      .sorted { ($0.allDay ? 0 : 1, $0.start) < ($1.allDay ? 0 : 1, $1.start) }
  }
}

/// A month as a grid of weeks (rows of 7). Days outside the month are nil. Respects the first weekday.
public struct MonthGrid: Equatable, Sendable {
  public let weeks: [[Int?]]
  public let title: String          // "November 2026"
  public let weekdaySymbols: [String]   // very short, starting at the first weekday

  public init(containing date: Date, calendar: Calendar = .current) {
    let comps = calendar.dateComponents([.year, .month], from: date)
    let first = calendar.date(from: comps) ?? date
    let days = calendar.range(of: .day, in: .month, for: first)?.count ?? 30
    let lead = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
    var cells: [Int?] = Array(repeating: nil, count: lead) + (1...days).map { Optional($0) }
    while cells.count % 7 != 0 { cells.append(nil) }
    weeks = stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<$0 + 7]) }
    let f = DateFormatter(); f.calendar = calendar; f.locale = calendar.locale ?? .current
    f.setLocalizedDateFormatFromTemplate("MMMMyyyy")
    title = f.string(from: first)
    let sym = calendar.veryShortWeekdaySymbols
    weekdaySymbols = (0..<7).map { sym[(calendar.firstWeekday - 1 + $0) % 7] }
  }
}

// MARK: Timer

/// The timer card's start buttons, in minutes (Settings › Calendar & Timer). Up to four fit the card.
public enum TimerPresets {
  public static let defaults = [1, 5, 10, 25]
  public static let limit = 4
  public static let range = 1...(24 * 60)

  /// What the card shows: clamped to a day, without duplicates, shortest first, at most `limit`; never empty.
  public static func normalized(_ minutes: [Int]) -> [Int] {
    let m = Array(Set(minutes.map { min(max($0, range.lowerBound), range.upperBound) })).sorted().prefix(limit)
    return m.isEmpty ? defaults : Array(m)
  }

  /// "5m", "1h", "1h30" — short enough for the card's small buttons.
  public static func label(_ minutes: Int) -> String {
    minutes < 60 ? "\(minutes)m" : minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h\(String(format: "%02d", minutes % 60))"
  }
}


/// A countdown with presets and a ring. Time is passed in, so the logic is tested without waiting.
public struct CountdownTimer: Equatable, Sendable {

  public enum State: Equatable, Sendable { case idle, running(endsAt: Date), paused(remaining: Double), finished }
  public private(set) var state: State = .idle
  public private(set) var total: Double = 0

  public init() {}

  public mutating func start(seconds: Double, now: Date) {
    guard seconds > 0 else { return }
    total = seconds; state = .running(endsAt: now.addingTimeInterval(seconds))
  }
  public mutating func pause(now: Date) {
    if case .running(let end) = state { state = .paused(remaining: max(0, end.timeIntervalSince(now))) }
  }
  public mutating func resume(now: Date) {
    if case .paused(let r) = state { state = .running(endsAt: now.addingTimeInterval(r)) }
  }
  /// Adds time (the "+1 min" button); works while running or paused.
  public mutating func add(_ seconds: Double, now: Date) {
    switch state {
    case .running(let end): total += seconds; state = .running(endsAt: end.addingTimeInterval(seconds))
    case .paused(let r): total += seconds; state = .paused(remaining: r + seconds)
    default: start(seconds: seconds, now: now)
    }
  }
  public mutating func cancel() { state = .idle; total = 0 }
  /// Call when the one-shot end timer fires (or at any time): returns true once, on the transition to finished.
  public mutating func tick(now: Date) -> Bool {
    if case .running(let end) = state, end <= now { state = .finished; return true }
    return false
  }
  public mutating func dismiss() { if state == .finished { state = .idle; total = 0 } }

  public var isActive: Bool { switch state { case .running, .paused: true; default: false } }
  public func remaining(now: Date) -> Double {
    switch state {
    case .idle: 0
    case .finished: 0
    case .paused(let r): r
    case .running(let end): max(0, end.timeIntervalSince(now))
    }
  }
  /// 0 at start, 1 when done.
  public func progress(now: Date) -> Double { total > 0 ? min(1, max(0, 1 - remaining(now: now) / total)) : (state == .finished ? 1 : 0) }

  /// "4:05", "1:02:00".
  public static func format(_ seconds: Double) -> String {
    let s = Int(seconds.rounded(.up))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
  }
}

/// A stopwatch next to the timer: start, pause, resume, reset. Counts from wall-clock dates, so nothing ticks unless
/// something is on screen.
public struct Stopwatch: Equatable, Sendable {
  public enum State: Equatable, Sendable { case idle, running(since: Date, banked: Double), paused(elapsed: Double) }
  public private(set) var state: State = .idle
  public init() {}

  public mutating func start(now: Date) {
    switch state {
    case .idle: state = .running(since: now, banked: 0)
    case .paused(let e): state = .running(since: now, banked: e)
    case .running: break
    }
  }
  public mutating func pause(now: Date) { if case .running = state { state = .paused(elapsed: elapsed(now: now)) } }
  public mutating func toggle(now: Date) { if case .running = state { pause(now: now) } else { start(now: now) } }
  public mutating func reset() { state = .idle }

  public var isRunning: Bool { if case .running = state { true } else { false } }
  /// "0:42", "12:05", "1:02:09": whole seconds passed (rounded down, unlike a countdown).
  public static func format(_ seconds: Double) -> String { CountdownTimer.format(seconds.rounded(.down)) }
  /// Running or paused with time on it: it shows beside the notch.
  public var isActive: Bool { state != .idle }
  public func elapsed(now: Date) -> Double {
    switch state {
    case .idle: 0
    case .running(let since, let banked): banked + max(0, now.timeIntervalSince(since))
    case .paused(let e): e
    }
  }
}
