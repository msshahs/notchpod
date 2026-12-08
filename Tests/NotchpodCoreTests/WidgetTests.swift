import CoreGraphics
import Foundation
import Testing
@testable import NotchpodCore

@Suite struct LayoutTests {
  @Test func parsesDedupesAndCaps() {
    #expect(WidgetLayout(raw: "music,shelf,music,calendar,timer,clipboard,notes").widgets == [.music, .shelf, .calendar, .timer, .clipboard])
    #expect(WidgetLayout(raw: "bogus,timer").widgets == [.timer])          // unknown names from a newer version dropped
    #expect(WidgetLayout(raw: nil) == .standard && WidgetLayout(raw: "") == .standard)
    #expect(WidgetLayout(raw: "bogus").widgets == [.music])                // never empty
    #expect(WidgetLayout(raw: WidgetLayout.standard.raw) == .standard)
  }
  @Test func addRemoveMove() {
    var l = WidgetLayout([.music, .shelf])
    l.add(.timer); l.add(.timer); #expect(l.widgets == [.music, .shelf, .timer])
    l.add(.calendar); l.add(.calculator); #expect(l.widgets.count == 5 && !l.canAdd)
    l.add(.notes); #expect(l.widgets.count == 5)                            // five at most
    l.remove(.calculator)
    l.move(.calendar, to: 0); #expect(l.widgets == [.calendar, .music, .shelf, .timer])
    l.move(.calendar, to: 99); #expect(l.widgets.last == .calendar)
    l.remove(.music); l.remove(.shelf); l.remove(.timer); l.remove(.calendar)
    #expect(l.widgets == [.calendar])                                       // the last one stays
    #expect(l.available.count == WidgetKind.allCases.count - 1)
  }
  @Test func openSizeGrowsWithWidgetsAndSize() {
    let one = IslandSize.standard.openSize(for: WidgetLayout([.timer]), notchHeight: 32)
    let four = IslandSize.standard.openSize(for: WidgetLayout([.music, .shelf, .calendar, .timer]), notchHeight: 32)
    #expect(one.width == 452)                                               // a lone timer: 400 + 2 × (12 + 14)
    let expected: CGFloat = 1038  // 260 + 220 + 300 + 170 + 3 gaps of 12 + 2 × (12 padding + 14 ears)
    #expect(four.width == expected)
    #expect(IslandSize.standard.openSize(for: WidgetLayout([.music, .shelf, .calendar, .timer]), notchHeight: 32, maxWidth: 900).width == 900)
    #expect(IslandSize.large.openSize(for: .standard, notchHeight: 32).height > IslandSize.compact.openSize(for: .standard, notchHeight: 32).height)
  }
  /// Every widget set of 1–5 in every order, at every size: cards never intersect, keep the gap, and stay inside the
  /// open island with its side and bottom padding (so nothing runs under a neighbour or off the island).
  @Test func cardsNeverOverlapInAnyLayout() {
    func permutations(_ a: [WidgetKind]) -> [[WidgetKind]] {
      a.count <= 1 ? [a] : a.indices.flatMap { i in permutations(Array(a[..<i] + a[(i + 1)...])).map { [a[i]] + $0 } }
    }
    func subsets(_ k: Int) -> [[WidgetKind]] {
      k == 0 ? [[]] : WidgetKind.allCases.indices.flatMap { i in subsets(k - 1).filter { ($0.first.flatMap { WidgetKind.allCases.firstIndex(of: $0) } ?? 99) > i }.map { [WidgetKind.allCases[i]] + $0 } }
    }
    var checked = 0
    for k in 1...WidgetLayout.limit {
      for set in subsets(k) {
        for order in permutations(set) {
          let l = WidgetLayout(order)
          for size in IslandSize.allCases {
            // Every island width the app can be given: natural, capped by a small screen, or wider than needed.
            let natural = size.openSize(for: l, notchHeight: 32)
            for width in [natural.width, size.openSize(for: l, notchHeight: 32, maxWidth: 720).width, natural.width + 140] {
              let f = size.cardFrames(for: l, notchHeight: 32, islandWidth: width)
              #expect(f.count == order.count)
              for (a, b) in zip(f, f.dropFirst()) {
                #expect(!a.intersects(b) && abs(b.minX - a.maxX - IslandSize.gap) < 0.5)   // exactly the gap
              }
              // Same padding on both sides as between cards, and at the bottom: nothing flush with the edge or cut off.
              let side = IslandSize.pad + IslandSize.ear
              #expect(abs(f.first!.minX - side) < 0.5 && abs(width - f.last!.maxX - side) < 0.5)
              #expect(f.allSatisfy { abs(natural.height - $0.maxY - IslandSize.pad) < 1 && $0.minY >= 32 && $0.width >= 80 })
            }
            checked += 1
          }
        }
      }
    }
    #expect(checked == (10 + 90 + 720 + 5040 + 30240) * 3)   // 10 widget kinds, up to 5
  }

  @Test func singleWidgetFillsTheIsland() {
    for k in WidgetKind.allCases {
      let l = WidgetLayout([k]), size = IslandSize.standard.openSize(for: l, notchHeight: 32)
      let f = IslandSize.standard.cardFrames(for: l, notchHeight: 32, islandWidth: size.width)
      #expect(f.count == 1 && f[0].width == size.width - 2 * (IslandSize.pad + IslandSize.ear))
      #expect(f[0].width > k.width)                              // the solo card is the wide one, not a small card centred
    }
  }
  /// Measured on the drawn outline (what the screen shows), not the shape's frame: the gap from the
  /// island's left edge to the first card, between cards, from the last card to the right edge, below the cards and
  /// between the notch row and the cards is one value G, for 1–4 widgets at every island width.
  @Test func gapsAreEqualOnTheDrawnIsland() {
    let sets: [[WidgetKind]] = [[.music], [.timer], [.music, .clipboard], [.music, .shelf, .calendar], [.calendar, .timer],
                                [.music, .shelf, .calendar, .timer], [.music, .shelf, .calendar, .clipboard]]
    for set in sets {
      for size in IslandSize.allCases {
        let w = WidgetLayout(set), natural = size.openSize(for: w, notchHeight: 32)
        for width in [natural.width, size.openSize(for: w, notchHeight: 32, maxWidth: 720).width, natural.width + 140] {
          let l = IslandLayout(screen: mbp, config: IslandConfig(openSize: CGSize(width: width, height: natural.height)))
          let path = l.path(.open), shape = l.shapeRect(.open)   // y-up, panel coordinates
          let cards = size.cardFrames(for: w, notchHeight: 32, islandWidth: shape.width)
            .map { CGRect(x: shape.minX + $0.minX, y: shape.maxY - $0.maxY, width: $0.width, height: $0.height) }
          let y = cards[0].midY
          let left = stride(from: shape.minX, to: shape.maxX, by: 0.25).first { path.contains(CGPoint(x: $0, y: y)) }!
          let right = stride(from: shape.maxX, to: shape.minX, by: -0.25).first { path.contains(CGPoint(x: $0, y: y)) }! + 0.25
          var gaps = [cards[0].minX - left, right - cards.last!.maxX]
          for (a, b) in zip(cards, cards.dropFirst()) { gaps.append(b.minX - a.maxX) }
          for c in cards {
            let bottom = stride(from: shape.minY, to: shape.maxY, by: 0.25).first { path.contains(CGPoint(x: c.midX, y: $0)) }!
            gaps += [c.minY - bottom, (shape.maxY - 32) - c.maxY]
          }
          #expect(gaps.allSatisfy { abs($0 - IslandSize.gap) <= 0.5 }, "\(set) \(size) width \(width): \(gaps)")
        }
      }
    }
  }
  /// Cards in the row share one top and one height.
  @Test func cardsInARowHaveEqualHeights() {
    for set in [[WidgetKind.music, .clipboard], [.music, .shelf, .calendar, .clipboard], [.calendar, .timer]] {
      let f = IslandSize.standard.cardFrames(for: WidgetLayout(set), notchHeight: 32, islandWidth: 900)
      #expect(Set(f.map(\.minY)).count == 1 && Set(f.map(\.height)).count == 1)
    }
  }
  @Test func islandCornersAreConcentricWithCards() {
    #expect(IslandSize.openBottomRadius == IslandSize.cardRadius + IslandSize.pad)
    #expect(IslandLayout(screen: mbp).shape(.open).bottomRadius == IslandSize.openBottomRadius)
  }

  @Test func configDrivesTheOpenShapeAndPanel() {
    let size = IslandSize.standard.openSize(for: WidgetLayout([.music, .shelf, .calendar, .timer]), notchHeight: 32)
    let l = IslandLayout(screen: mbp, config: IslandConfig(openSize: size))
    #expect(l.shape(.open).width == size.width && l.shape(.open).height == size.height)
    #expect(l.panelFrame.width == size.width + 2 * IslandLayout.shadowPad && l.panelFrame.midX == 756)
    for s in IslandState.allCases { #expect(l.panelFrame.contains(l.windowFrame(s))) }
  }
}

@Suite struct IslandOutlineTests {
  @Test func compactSitsBetweenClosedAndWing() {
    let l = IslandLayout(screen: mbp)
    #expect(l.shape(.compact).width == 185 + 2 * IslandLayout.compactWing && l.shape(.compact).height == 32)
    #expect(l.shape(.closed).width < l.shape(.compact).width && l.shape(.compact).width < l.shape(.wing).width)
  }
  /// The hover swell grows the drawn island by the same amount on the left, the right and the bottom — past the
  /// hardware notch for the closed island, past the live activity's own body for the compact one.
  @Test func hoverSwellGrowsEvenly() {
    let l = IslandLayout(screen: mbp), d = IslandLayout.swellOutset
    func body(_ s: IslandState) -> CGRect {   // drawn edges halfway down the notch row, bottom at the centre (y-up)
      let p = l.path(s), r = l.shapeRect(s), y = r.maxY - 16
      let a = stride(from: r.minX, to: r.maxX, by: 0.25).first { p.contains(CGPoint(x: $0, y: y)) }!
      let b = stride(from: r.maxX, to: r.minX, by: -0.25).first { p.contains(CGPoint(x: $0, y: y)) }! + 0.25
      let bottom = stride(from: r.minY, to: r.maxY, by: 0.25).first { p.contains(CGPoint(x: r.midX, y: $0)) }!
      return CGRect(x: a, y: bottom, width: b - a, height: r.maxY - bottom)
    }
    let notch = CGRect(x: l.shapeRect(.closed).minX, y: l.shapeRect(.closed).minY, width: 185, height: 32)
    for (rest, swell) in [(notch, body(.peek)), (body(.compact), body(.compactPeek))] {
      #expect(abs(rest.minX - swell.minX - d) <= 0.5 && abs(swell.maxX - rest.maxX - d) <= 0.5)
      #expect(abs(rest.minY - swell.minY - d) <= 0.5)
    }
    #expect(displayedState(hover: .peek, wingActive: false, compactActive: true) == .compactPeek)
    #expect(displayedState(hover: .peek, wingActive: false, compactActive: false) == .peek)
    #expect(l.shape(.compactPeek).width < l.shape(.open).width)
  }
  /// Content in a pop-up starts after the bottom curve and is never clipped: the side always holds its content
  /// plus the inset (up to the widest pop-up), and short labels ("Low battery", "Disconnected") never truncate.
  @Test func wingsFitTheirContentWithInsets() {
    for content in stride(from: 20.0, through: 200.0, by: 5.0) {
      let side = IslandLayout.wingSide(content: content)
      #expect(side >= IslandLayout.wingMinSide && side <= IslandLayout.wingWidth)
      if side < IslandLayout.wingWidth { #expect(side - content >= IslandLayout.wingInset + 10) }   // ears (10) + inset + gap
    }
    #expect(IslandLayout.wingInset >= IslandLayout(screen: mbp).shape(.wing).bottomRadius)        // inset clears the curve
    // ~11 pt semibold: "Low battery" + icon ≈ 85 pt, "Disconnected" ≈ 95 pt: both fit without truncation.
    #expect(IslandLayout.wingSide(content: 95) < IslandLayout.wingWidth)
    let l = IslandLayout(screen: mbp)
    // Live activities: "10:30" (≈ 32 pt at 11 pt semibold) gets its full width plus the inset, never clipped.
    let side = IslandLayout.compactSide(content: 32)
    #expect(side >= 10 + 12 + 32 + 6 && l.shape(.compact, side: side).width == 185 + 2 * side)
    #expect(IslandLayout.compactSide(content: 10) == IslandLayout.compactWing)
    #expect(l.shape(.compactPeek, side: side).width > l.shape(.compact, side: side).width)
    #expect(l.wingShape(side: 60).width == 185 + 2 * IslandLayout.wingMinSide)
    #expect(l.panelFrame.width >= l.wingShape(side: 500).width)
  }
  @Test func menuBarSafeWingsGrowDownNotSideways() {
    let beside = IslandLayout(screen: mbp), below = IslandLayout(screen: mbp, config: IslandConfig(wingStyle: .below))
    #expect(below.shape(.wing).width < beside.shape(.wing).width)
    #expect(below.shape(.wing).height > 32)
    // The part at menu-bar height is never wider than a 240 pt drop-down (the beside wings are 337 pt).
    #expect(below.shape(.wing).width <= 240)
  }
  @Test func everyStateInterpolates() {
    func kinds(_ p: CGPath) -> [CGPathElementType] { var k: [CGPathElementType] = []; p.applyWithBlock { k.append($0.pointee.type) }; return k }
    for cfg in [IslandConfig(), IslandConfig(wingStyle: .below), IslandConfig(islandMac: true)] {
      let l = IslandLayout(screen: mbp, config: cfg)
      let k = IslandState.allCases.map { kinds(l.path($0)) } + [kinds(l.wingPath(side: 90))]
      #expect(k.allSatisfy { $0 == k[0] })
    }
  }
  @Test func islandMacSitsBesideApplesCapsule() {
    let l = IslandLayout(screen: mbp, config: IslandConfig(islandMac: true))
    #expect(!l.hasNotch)                                     // nothing drawn at rest over Apple's capsule
    #expect(l.core.minX >= mbp.notchRect!.maxX + 8)          // anchored to its right
    #expect(l.shape(.closed).width == 0)
    // An external display is unaffected by island mode.
    let e = IslandLayout(screen: ext, config: IslandConfig(islandMac: true))
    #expect(e.core == IslandLayout(screen: ext).core)
  }
}

@Suite struct ShakeTests {
  func run(_ xs: [Double], dt: Double = 0.05, _ s: ShakeDetector.Sensitivity = .normal) -> Int {
    var d = ShakeDetector(sensitivity: s); var fired = 0
    for (i, x) in xs.enumerated() where d.feed(x: x, t: Double(i) * dt) { fired += 1 }
    return fired
  }
  @Test func quickShakeFiresOnce() {
    let shake: [Double] = [0, 20, 40, 60, 30, 0, -20, 10, 40, 60, 30, 0, -20, 20, 60, 20, -20]
    #expect(run(shake) == 1)
  }
  @Test func straightDragNeverFires() { #expect(run((0..<60).map { Double($0) * 8 }) == 0) }
  @Test func smallWobbleIgnored() { #expect(run([0, 10, 0, 10, 0, 10, 0, 10, 0, 10, 0]) == 0) }
  @Test func slowBackAndForthIgnored() {
    // Same strokes but spread over seconds: reversals fall out of the 0.7 s window.
    #expect(run([0, 60, 0, 60, 0, 60, 0], dt: 0.6) == 0)
  }
  @Test func sensitivityChangesTheBar() {
    let twoReversals: [Double] = [0, 50, 0, 50]
    #expect(run(twoReversals, .gentle) == 1)
    #expect(run(twoReversals, .normal) == 0)
  }
  @Test func resetAllowsANewDrag() {
    var d = ShakeDetector(sensitivity: .gentle)
    var n = 0
    for (i, x) in [0.0, 50, 0, 50].enumerated() where d.feed(x: x, t: Double(i) * 0.05) { n += 1 }
    d.reset()
    for (i, x) in [0.0, 50, 0, 50].enumerated() where d.feed(x: x, t: Double(i) * 0.05) { n += 1 }
    #expect(n == 2)
  }
}

@Suite struct ClipboardTests {
  let now = Date(timeIntervalSince1970: 1_800_000_000)
  @Test func classifies() {
    #expect(ClipItem.classify("https://example.com/a?b=1") == .link)
    #expect(ClipItem.classify("mailto:a@b.co") == .link)
    #expect(ClipItem.classify("#B7F34A") == .color && ClipItem.classify("#fff") == .color)
    #expect(ClipItem.classify("123456") == .text)                          // a number is not a colour
    #expect(ClipItem.classify("see https://x.com") == .text)
    #expect(ClipItem.classify("example.com") == .text)
  }
  @Test func neverStoresSecrets() {
    #expect(!ClipPolicy.shouldCapture(types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"], sourceBundleID: nil, ignoredApps: []))
    #expect(!ClipPolicy.shouldCapture(types: ["public.utf8-plain-text", "org.nspasteboard.TransientType"], sourceBundleID: nil, ignoredApps: []))
    #expect(!ClipPolicy.shouldCapture(types: ["public.utf8-plain-text"], sourceBundleID: "com.apple.Passwords", ignoredApps: ClipPolicy.defaultIgnoredApps))
    #expect(!ClipPolicy.shouldCapture(types: [], sourceBundleID: nil, ignoredApps: []))
    #expect(ClipPolicy.shouldCapture(types: ["public.utf8-plain-text"], sourceBundleID: "com.apple.Safari", ignoredApps: ClipPolicy.defaultIgnoredApps))
  }
  @Test func dedupesToTopAndKeepsPin() {
    var h = ClipHistory()
    h.add(ClipItem(kind: .text, text: "a", date: now), limit: 10, retention: .forever, now: now)
    h.add(ClipItem(kind: .text, text: "b", date: now), limit: 10, retention: .forever, now: now)
    h.togglePin(h.items[1].id)
    h.add(ClipItem(kind: .text, text: "a", date: now.addingTimeInterval(5)), limit: 10, retention: .forever, now: now)
    #expect(h.items.map(\.text) == ["a", "b"] && h.items[0].pinned)
  }
  @Test func trimsBySizeAndAgeButKeepsPinned() {
    var h = ClipHistory()
    for i in 0..<5 { h.add(ClipItem(kind: .text, text: "\(i)", date: now.addingTimeInterval(Double(i))), limit: 100, retention: .forever, now: now) }
    h.togglePin(h.items.last!.id)                                           // "0", the oldest
    let dropped = h.add(ClipItem(kind: .text, text: "new", date: now), limit: 3, retention: .forever, now: now)
    #expect(h.items.map(\.text) == ["new", "4", "3", "0"] && dropped.map(\.text) == ["1", "2"])
    let old = h.trim(limit: 100, retention: .day, now: now.addingTimeInterval(2 * 86_400))
    #expect(h.items.map(\.text) == ["0"] && old.count == 3)
  }
  @Test func filtersAndSearches() {
    var h = ClipHistory()
    for t in ["hello world", "https://apple.com", "#FF0000", "Héllo again"] {
      h.add(ClipItem(kind: ClipItem.classify(t), text: t, date: now, sourceApp: "Notes"), limit: 10, retention: .forever, now: now)
    }
    #expect(h.filtered(query: "hello", kind: nil).count == 2)               // diacritic-insensitive
    #expect(h.filtered(query: "", kind: .link).map(\.text) == ["https://apple.com"])
    #expect(h.filtered(query: "notes", kind: .color).count == 1)           // matches the source app
    #expect(h.filtered(query: "", kind: nil, pinnedOnly: true).isEmpty)
    var c = h; c.togglePin(c.items[0].id)
    let a = c.clear(keepPinned: true)
    #expect(a.count == 3 && c.items.count == 1)
    let b = c.clear(keepPinned: false)
    #expect(b.count == 1 && c.items.isEmpty)
  }
  @Test func ages() {
    #expect(ageLabel(now, now: now) == "Just now")
    #expect(ageLabel(now.addingTimeInterval(-125), now: now) == "2 min ago")
    #expect(ageLabel(now.addingTimeInterval(-7200), now: now) == "2 h ago")
  }
  @Test func historyRoundTripsAsJSON() throws {
    var h = ClipHistory(); h.add(ClipItem(kind: .link, text: "https://a.b", date: now), limit: 5, retention: .forever, now: now)
    let back = try JSONDecoder().decode(ClipHistory.self, from: JSONEncoder().encode(h))
    #expect(back == h)
  }
}

@Suite struct CalendarTests {
  var cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Phoenix")!; c.locale = Locale(identifier: "en_US"); return c }()
  func at(_ h: Int, _ m: Int = 0, day: Int = 26) -> Date { cal.date(from: DateComponents(year: 2026, month: 11, day: day, hour: h, minute: m))! }

  @Test func headlinePicksCurrentThenSoon() {
    let standup = AgendaEvent(id: "1", title: "Standup", start: at(10), end: at(10, 30), allDay: false)
    let lunch = AgendaEvent(id: "2", title: "Lunch", start: at(12), end: at(13), allDay: false)
    let holiday = AgendaEvent(id: "3", title: "Thanksgiving", start: at(0), end: at(0, day: 27), allDay: true)
    let all = [holiday, lunch, standup]
    #expect(Agenda.headline(all, now: at(9, 30))?.title == "Standup")       // within the hour
    #expect(Agenda.headline(all, now: at(8)) == nil)                         // too far ahead; all-day never headlines
    #expect(Agenda.headline(all, now: at(10, 10))?.title == "Standup")       // in progress
    #expect(Agenda.headline(all, now: at(10, 40)) == nil)
    #expect(Agenda.headline(all, now: at(11, 30))?.title == "Lunch")
    #expect(Agenda.nextChange(all, now: at(8)) == at(9))                     // standup enters the window at 9:00
    #expect(Agenda.nextChange(all, now: at(10, 10)) == at(10, 30))
  }
  @Test func labels() {
    let label = { (e: AgendaEvent, now: Date) in Agenda.timeLabel(e, now: now, calendar: cal).replacingOccurrences(of: "\u{202F}", with: " ") }
    let e = AgendaEvent(id: "1", title: "Standup", start: at(10), end: at(10, 30), allDay: false)
    #expect(label(e, at(9)) == "10:00 AM")
    #expect(label(e, at(10, 5)) == "Now · until 10:30 AM")
    #expect(label(e, at(9, day: 25)) == "Tomorrow 10:00 AM")
    #expect(Agenda.compactLabel(e, now: at(10, 5), calendar: cal) == "Now")
    #expect(Agenda.compactLabel(e, now: at(9), calendar: cal) == "10:00")   // no AM/PM: fits beside the notch
    #expect(Agenda.timeLabel(AgendaEvent(id: "2", title: "x", start: at(0), end: at(0, day: 27), allDay: true), now: at(9), calendar: cal) == "All day")
  }
  @Test func dayList() {
    let a = AgendaEvent(id: "a", title: "Late", start: at(18), end: at(19), allDay: false)
    let b = AgendaEvent(id: "b", title: "Early", start: at(8), end: at(9), allDay: false)
    let c = AgendaEvent(id: "c", title: "Holiday", start: at(0), end: at(0, day: 27), allDay: true)
    let d = AgendaEvent(id: "d", title: "Tomorrow", start: at(9, day: 27), end: at(10, day: 27), allDay: false)
    #expect(Agenda.events(on: at(12), in: [a, b, c, d], calendar: cal).map(\.title) == ["Holiday", "Early", "Late"])
  }
  @Test func monthGrid() {
    let g = MonthGrid(containing: at(12), calendar: cal)                     // November 2026 starts on a Sunday
    #expect(g.title == "November 2026")
    #expect(g.weeks.first?.first == 1 && g.weeks.allSatisfy { $0.count == 7 })
    #expect(g.weeks.flatMap { $0 }.compactMap { $0 }.count == 30)
    var mon = cal; mon.firstWeekday = 2
    let m = MonthGrid(containing: at(12), calendar: mon)
    #expect(m.weeks.first?.prefix(6).allSatisfy { $0 == nil } == true && m.weeks.first?.last == 1)
    #expect(m.weekdaySymbols.first == "M")
  }
}

@Suite struct TimerTests {
  let t0 = Date(timeIntervalSince1970: 0)
  @Test func runPauseResumeFinish() {
    var t = CountdownTimer()
    t.start(seconds: 300, now: t0)
    #expect(t.isActive && t.remaining(now: t0.addingTimeInterval(60)) == 240)
    #expect(abs(t.progress(now: t0.addingTimeInterval(150)) - 0.5) < 1e-9)
    t.pause(now: t0.addingTimeInterval(100))
    #expect(t.remaining(now: t0.addingTimeInterval(1000)) == 200)            // paused: time doesn't run
    t.resume(now: t0.addingTimeInterval(1000))
    let early = t.tick(now: t0.addingTimeInterval(1100)), due = t.tick(now: t0.addingTimeInterval(1200))
    #expect(!early && due && t.state == .finished)
    let again = t.tick(now: t0.addingTimeInterval(1300))
    #expect(!again)                                                          // fires once
    #expect(t.progress(now: t0) == 1)
    t.dismiss(); #expect(t.state == .idle)
  }
  @Test func addTimeAndCancel() {
    var t = CountdownTimer()
    t.add(60, now: t0); #expect(t.remaining(now: t0) == 60)                  // +1 min on an idle timer starts one
    t.add(60, now: t0); #expect(t.remaining(now: t0) == 120 && t.total == 120)
    t.cancel(); #expect(t.state == .idle && !t.isActive)
    t.start(seconds: 0, now: t0); #expect(t.state == .idle)
  }
  @Test func format() {
    #expect(CountdownTimer.format(245) == "4:05")
    #expect(CountdownTimer.format(0.2) == "0:01")                            // rounds up: never shows 0:00 early
    #expect(CountdownTimer.format(3720) == "1:02:00")
  }
}

@Suite struct RuleTests {
  @Test func exceptions() {
    let e = AppExceptions(hideWhileFrontmost: ["us.zoom.xos"], muteNowPlaying: ["Spotify"])
    #expect(e.hidesIsland(frontmost: "us.zoom.xos") && !e.hidesIsland(frontmost: "com.apple.Safari") && !e.hidesIsland(frontmost: nil))
    #expect(!e.showsNowPlaying(from: "Spotify") && e.showsNowPlaying(from: "Music"))
  }
  @Test func islandMacMode() {
    #expect(IslandMacMode.on.isActive(model: "Mac17,7", osMajor: 26))
    #expect(!IslandMacMode.off.isActive(model: "Mac99,1", osMajor: 27, osHasIsland: true))
    #expect(!IslandMacMode.automatic.isActive(model: "Mac17,7", osMajor: 26, osHasIsland: true))   // island Macs ship with 27+
    #expect(IslandMacMode.automatic.isActive(model: "Mac17,7", osMajor: 27, osHasIsland: true))
    #expect(!IslandMacMode.automatic.isActive(model: "Mac17,7", osMajor: 27))
  }
  @Test func islandMacTurnsOffDuplicates() {
    #expect(WingKind.volume.defaultOn(islandMac: true))
    for k in [WingKind.battery, .focus, .nowPlaying, .bluetooth] { #expect(!k.defaultOn(islandMac: true)) }
    #expect(WingKind.battery.defaultOn(islandMac: false) && !WingKind.bluetooth.defaultOn(islandMac: false))
  }
  @Test func convertNamesBesideTheOriginal() {
    let src = URL(fileURLWithPath: "/Users/a/Pictures/photo 2.heic")
    #expect(convertedURL(for: src, to: .jpg, exists: { _ in false }).path == "/Users/a/Pictures/photo 2.jpg")
    let taken: Set<String> = ["/Users/a/Pictures/photo 2.jpg", "/Users/a/Pictures/photo 2 2.jpg"]
    #expect(convertedURL(for: src, to: .jpg, exists: { taken.contains($0.path) }).path == "/Users/a/Pictures/photo 2 3.jpg")
    let png = URL(fileURLWithPath: "/x/a.png")                               // same format: never the original's own path
    #expect(convertedURL(for: png, to: .png, exists: { _ in false }).path == "/x/a 2.png")
    #expect(ConvertFormat.canConvert(src) && !ConvertFormat.canConvert(URL(fileURLWithPath: "/x/a.pdf")))
  }
  @Test func grants() {
    let home = URL(fileURLWithPath: "/Users/a"), docs = URL(fileURLWithPath: "/Users/a/Docs")
    #expect(grantCovering(URL(fileURLWithPath: "/Users/a/Docs/x"), in: [docs]) == docs)
    #expect(grantCovering(URL(fileURLWithPath: "/Users/a/Docs2"), in: [docs]) == nil)
    #expect(grantCovering(URL(fileURLWithPath: "/Users/a/Desktop"), in: [docs, home]) == home)
  }
  @Test func shelfList() {
    var s = ShelfList()
    s.add(["/a", "/b"]); s.add(["/c", "/a"])
    #expect(s.paths == ["/c", "/a", "/b"])
    let over = s.add((0..<45).map { "/f\($0)" })
    #expect(s.paths.count == ShelfList.limit && over.count == 8 && over.last == "/b")
    s.remove("/f0"); #expect(!s.paths.contains("/f0"))
  }
  @Test func tourCopyIsShort() {
    for p in TourPage.allCases {
      #expect(p.title.count <= 48 && p.text.count <= 200)
    }
    #expect(TourPage.permissions.text.contains("Nothing leaves your Mac"))
  }
}

@Suite struct MusicPresenceTests {
  let t0 = Date(timeIntervalSince1970: 1_800_000_000)
  @Test func pausedSongStaysForTheGraceThenGoes() {
    #expect(MusicPresence.showsCompact(playing: true, pausedAt: nil, now: t0))
    #expect(MusicPresence.showsCompact(playing: false, pausedAt: t0, now: t0.addingTimeInterval(3.9)))
    #expect(!MusicPresence.showsCompact(playing: false, pausedAt: t0, now: t0.addingTimeInterval(MusicPresence.pauseGrace)))
    #expect(!MusicPresence.showsCompact(playing: false, pausedAt: nil, now: t0))
    #expect(MusicPresence.pauseGrace >= 3 && MusicPresence.pauseGrace <= 5)
  }
  @Test func oneShotAtTheEndOfTheGrace() {
    #expect(MusicPresence.nextChange(playing: false, pausedAt: t0, now: t0.addingTimeInterval(1)) == t0.addingTimeInterval(MusicPresence.pauseGrace))
    #expect(MusicPresence.nextChange(playing: false, pausedAt: t0, now: t0.addingTimeInterval(10)) == nil)
    #expect(MusicPresence.nextChange(playing: true, pausedAt: t0, now: t0) == nil)
  }
}

@Suite struct MonthScrollTests {
  @Test func oneStepPerGesture() {
    var m = MonthScroller()
    #expect(m.feed(deltaY: 0, phase: .began) == nil)
    #expect(m.feed(deltaY: -10, phase: .changed) == nil)
    #expect(m.feed(deltaY: -10, phase: .changed) == 1)       // fingers up past the threshold: next month
    #expect(m.feed(deltaY: -40, phase: .changed) == nil)     // still the same gesture
    #expect(m.feed(deltaY: -40, phase: .momentum) == nil)    // a fling never skips months
    _ = m.feed(deltaY: 0, phase: .ended)
    _ = m.feed(deltaY: 0, phase: .began)
    #expect(m.feed(deltaY: 25, phase: .changed) == -1)       // the other way: previous month
    #expect(m.feed(deltaY: 3, phase: .wheel) == -1 && m.feed(deltaY: -3, phase: .wheel) == 1)
  }
  @Test func shiftClampsTheDay() {
    var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
    let jan31 = c.date(from: DateComponents(year: 2027, month: 1, day: 31))!
    let feb = MonthGrid.shift(jan31, by: 1, calendar: c)
    #expect(c.component(.month, from: feb) == 2 && c.component(.day, from: feb) == 28)
    let dec = MonthGrid.shift(jan31, by: -1, calendar: c)
    #expect(c.component(.month, from: dec) == 12 && c.component(.year, from: dec) == 2026)
  }
}

@Suite struct BrowserTrackTests {
  @Test func youTubeMusicTitles() {
    #expect(BrowserTrack.parse(title: "Open Road Lights • June Arden - YouTube Music", url: "https://music.youtube.com/watch?v=x")
            == BrowserTrack(title: "Open Road Lights", artist: "June Arden", site: .youTubeMusic))
    #expect(BrowserTrack.parse(title: "Dry Spell - Kacey Musgraves • Deeper Well • 2024 - YouTube Music", url: "https://music.youtube.com/watch?v=y")
            == BrowserTrack(title: "Dry Spell", artist: "Kacey Musgraves", site: .youTubeMusic))
    #expect(BrowserTrack.parse(title: "YouTube Music", url: "https://music.youtube.com/") == nil)   // home tab: nothing playing
  }
  @Test func youTubeVideos() {
    #expect(BrowserTrack.parse(title: "(3) Lo-fi beats to study to - YouTube", url: "https://www.youtube.com/watch?v=z")
            == BrowserTrack(title: "Lo-fi beats to study to", artist: "", site: .youTube))
    #expect(BrowserTrack.parse(title: "YouTube", url: "https://www.youtube.com/") == nil)
    #expect(BrowserTrack.parse(title: "Some page", url: "https://example.com/watch") == nil)       // not YouTube
    #expect(BrowserTrack.parse(title: "Short clip - YouTube", url: "https://youtube.com/shorts/abc")?.title == "Short clip")
  }
  @Test func watcherOnlyRunsWithAYouTubeTab() {
    #expect(BrowserWatch.next(enabled: true, browsersRunning: true, youTubeTabOpen: true) == .checkAgain(after: BrowserWatch.interval))
    #expect(BrowserWatch.next(enabled: true, browsersRunning: true, youTubeTabOpen: false) == .stop)
    #expect(BrowserWatch.next(enabled: true, browsersRunning: false, youTubeTabOpen: true) == .stop)
    #expect(BrowserWatch.next(enabled: false, browsersRunning: true, youTubeTabOpen: true) == .stop)
    #expect(BrowserWatch.interval >= 3 && BrowserWatch.interval <= 5)
  }
}

@Suite struct ClipboardRowTests {
  /// Rows show the start of the text: leading spaces and blank lines dropped, breaks and runs of spaces as one space.
  @Test func rowTextStartsAtTheFirstVisibleCharacter() {
    let item = { (t: String) in ClipItem(kind: .text, text: t, date: Date()) }
    #expect(item(" journey HI: now").rowText == "journey HI: now")
    #expect(item("\n\n\tToday's queued posts\r\nshould go").rowText == "Today's queued posts should go")
    #expect(item("a  \u{2028} b").rowText == "a b")
    #expect(item("   ").rowText.isEmpty)
    #expect(item("\n  Line one\nLine two \n").trimmedText == "Line one\nLine two")
  }
}

@Suite struct FullScreenCoverTests {
  let screen = CGRect(x: 0, y: 0, width: 1512, height: 982), side = CGRect(x: 1512, y: 0, width: 1920, height: 1080)
  typealias W = FullScreenCover.Window
  @Test func coveringWindowOfTheFrontAppIsFullScreen() {
    #expect(FullScreenCover.covers(display: screen, frontPID: 7, windows: [W(pid: 7, layer: 0, bounds: screen)]))
    // Our own panel / the menu bar sit above at other layers and never count.
    #expect(FullScreenCover.covers(display: screen, frontPID: 7, windows: [W(pid: 1, layer: 25, bounds: screen), W(pid: 7, layer: 0, bounds: screen)]))
  }
  @Test func zoomedWindowBelowTheMenuBarIsNot() {
    let zoomed = CGRect(x: 0, y: 37, width: 1512, height: 945)
    #expect(!FullScreenCover.covers(display: screen, frontPID: 7, windows: [W(pid: 7, layer: 0, bounds: zoomed)]))
  }
  @Test func onlyTheFrontAppsTopWindowOnThatDisplayCounts() {
    // Another app's full-screen window behind the front one: not quiet.
    #expect(!FullScreenCover.covers(display: screen, frontPID: 7, windows: [W(pid: 7, layer: 0, bounds: CGRect(x: 100, y: 100, width: 600, height: 400)), W(pid: 9, layer: 0, bounds: screen)]))
    // A video full screen on the other display leaves this one alone.
    #expect(!FullScreenCover.covers(display: screen, frontPID: 7, windows: [W(pid: 7, layer: 0, bounds: side)]))
    #expect(FullScreenCover.covers(display: side, frontPID: 7, windows: [W(pid: 7, layer: 0, bounds: side)]))
    #expect(!FullScreenCover.covers(display: screen, frontPID: nil, windows: [W(pid: 7, layer: 0, bounds: screen)]))
  }
  @Test func batteryWingsHaveTheirKinds() {
    let p = { (ac: Bool, pc: Int) in PowerSnapshot(onAC: ac, charging: ac, charged: false, percent: pc) }
    #expect(PowerSnapshot.wing(from: p(false, 25), to: p(false, 19))?.kind == .lowBattery)
    #expect(PowerSnapshot.wing(from: p(false, 11), to: p(false, 10))?.kind == .veryLowBattery)
    #expect(PowerSnapshot.wing(from: p(false, 50), to: p(true, 50))?.kind == .charging)
    #expect(PowerSnapshot.wing(from: p(true, 50), to: p(false, 50))?.kind == .charging)
  }
}

@Suite struct ChromeFullScreenTests {
  // Real window list from Chrome's video full screen on a 1920×1080 display: toolbar strips first, content last.
  @Test func toolbarStripInFrontStillCountsAsFullScreen() {
    let d = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    let w: [FullScreenCover.Window] = [
      .init(pid: 7, layer: 0, bounds: CGRect(x: 0, y: -43, width: 1920, height: 41)),
      .init(pid: 7, layer: 0, bounds: CGRect(x: 0, y: -49, width: 1920, height: 47)),
      .init(pid: 7, layer: 0, bounds: CGRect(x: 0, y: 0, width: 1920, height: 115)),
      .init(pid: 7, layer: 0, bounds: d)]
    #expect(FullScreenCover.covers(display: d, frontPID: 7, windows: w))
    #expect(!FullScreenCover.covers(display: d, frontPID: 8, windows: w))
    #expect(!FullScreenCover.covers(display: d, frontPID: 7, windows: Array(w.prefix(3))))
  }
}

@Suite struct NotchFullScreenTests {
  // Real window list: Chrome video full screen on the built-in 1512×982 notched display.
  let d = CGRect(x: 0, y: 0, width: 1512, height: 982)
  var fullScreen: [FullScreenCover.Window] { [
    .init(pid: 7, layer: 26, bounds: CGRect(x: 0, y: 0, width: 1512, height: 33)),
    .init(pid: 7, layer: 0, bounds: CGRect(x: 0, y: -73, width: 1512, height: 41)),
    .init(pid: 7, layer: 0, bounds: CGRect(x: 0, y: 33, width: 1512, height: 115)),
    .init(pid: 7, layer: 0, bounds: CGRect(x: 0, y: 33, width: 1512, height: 949))] }
  @Test func notchedFullScreenCounts() {
    #expect(FullScreenCover.covers(display: d, frontPID: 7, windows: fullScreen, topInset: 33))
  }
  @Test func zoomedWindowUnderTheMenuBarDoesNot() {   // same content bounds, but no filler in the camera band
    let zoomed = fullScreen.filter { $0.layer == 0 }
    #expect(!FullScreenCover.covers(display: d, frontPID: 7, windows: zoomed, topInset: 33))
  }
  @Test func noNotchNeedsTheWholeDisplay() {
    #expect(!FullScreenCover.covers(display: d, frontPID: 7, windows: fullScreen, topInset: 0))
  }
}

@Suite struct FullScreenPopupsTests {
  @Test func defaultsAsTheOwnerChose() {
    let on: Set<PopupKind> = [.volume, .lowBattery, .veryLowBattery, .timerDone]
    let t = FullScreenPopups.load(stored: { _ in nil }, legacyApprovals: nil)
    #expect(Set(t.keys) == Set(PopupKind.listed) && !t.keys.contains(.other))
    for k in PopupKind.listed { #expect(FullScreenPopups.shows(k, t) == on.contains(k), "\(k)") }
    #expect(!FullScreenPopups.shows(.agentApproval, t) && !FullScreenPopups.shows(.agent, t))
  }
  @Test func filteringFollowsTheTable() {
    let w = VolumeReading.wing(from: .init(scalar: 0.4, muted: false), to: .init(scalar: 0.5, muted: false))!
    #expect(FullScreenPopups.shows(w.kind, [:]))
    #expect(!FullScreenPopups.shows(w.kind, [.volume: false]))
    #expect(FullScreenPopups.shows(.music, [.music: true]))
    #expect(!FullScreenPopups.shows(.other, [.other: true]))   // Test / Ready pop-ups always wait
    #expect(focusWing(on: true).kind == .focus && bluetoothWing(name: "AirPods", kind: .headphones, connected: true).kind == .bluetooth)
    #expect(NowPlaying.wing(from: nil, to: .init(title: "a", artist: "b", playing: true, source: "Music"))?.kind == .music)
  }
  @Test func migratesTheOldApprovalsSwitch() {
    // Set by the user (either way): kept. Never set: the new default (off). A stored table value always wins.
    #expect(FullScreenPopups.load(stored: { _ in nil }, legacyApprovals: true)[.agentApproval] == true)
    #expect(FullScreenPopups.load(stored: { _ in nil }, legacyApprovals: false)[.agentApproval] == false)
    #expect(FullScreenPopups.load(stored: { _ in nil }, legacyApprovals: nil)[.agentApproval] == false)
    #expect(FullScreenPopups.load(stored: { $0 == .agentApproval ? false : nil }, legacyApprovals: true)[.agentApproval] == false)
    #expect(FullScreenPopups.load(stored: { _ in nil }, legacyApprovals: true)[.agent] == false)   // only approvals move
  }
}

@Suite struct MirrorStartTests {
  /// Opens the island, optionally presses the card's Show / Hide button, closes; returns whether the camera ran.
  private func session(_ start: MirrorStart, _ last: inout Bool, toggle: Bool = false) -> (onOpen: Bool, afterClose: Bool) {
    var shown = start.shownOnOpen(lastShown: last)
    let onOpen = MirrorStart.cameraRuns(open: true, shown: shown)
    if toggle { shown.toggle(); last = shown }
    return (onOpen, MirrorStart.cameraRuns(open: false, shown: shown))
  }

  @Test func lastUsedRemembersHide() {
    var last = true                                   // first run: shown
    #expect(session(.last, &last, toggle: true) == (true, false))   // shown, then hidden
    #expect(session(.last, &last) == (false, false))  // stays hidden next time
    #expect(session(.last, &last, toggle: true) == (false, false))  // shown again by hand
    #expect(last && session(.last, &last).onOpen)    // and that is remembered too
  }

  @Test func fixedModesIgnoreTheLastChoice() {
    var last = false
    #expect(session(.show, &last).onOpen)
    last = true
    #expect(!session(.hide, &last).onOpen)
    #expect(session(.hide, &last, toggle: true) == (false, false) && last)   // a manual Show still updates "last used"
  }

  @Test func neverRunsClosed() {
    for s in MirrorStart.allCases { for l in [true, false] { #expect(!MirrorStart.cameraRuns(open: false, shown: s.shownOnOpen(lastShown: l))) } }
  }
}
