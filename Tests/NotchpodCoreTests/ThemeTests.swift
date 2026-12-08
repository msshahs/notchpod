import CoreGraphics
import Foundation
import Testing
@testable import NotchpodCore

@Suite struct ThemeChoiceTests {
  @Test func defaultIsClassicAndDrawsNothing() {
    #expect(ThemeChoice.default == .everyday(.classic))
    #expect(!ThemeChoice.default.decorated)
    #expect(ThemeChoice(raw: nil) == .default)
    #expect(ThemeChoice(raw: "") == .default)
  }
  @Test func everyChoiceRoundTripsThroughItsStoredValue() {
    let all = EverydayTheme.allCases.filter(\.available).map(ThemeChoice.everyday) + Festival.allCases.flatMap(\.choices)
    for c in all { #expect(ThemeChoice(raw: c.raw) == c) }
    #expect(ThemeChoice.christmas(.c1b).raw == "christmas.1b")
    #expect(ThemeChoice(raw: "christmas.9") == .christmas(.train))
  }
  @Test func unknownOrUnavailableFallsBackToClassic() {
    #expect(ThemeChoice(raw: "glow") == .everyday(.glow))  // the slots are filled now (Aurora)
    #expect(ThemeChoice(raw: "christmas.42") == .default)  // a newer version's look
    #expect(ThemeChoice(raw: "diwali.1") == .default)      // a festival this version doesn't have
    #expect(ThemeChoice(raw: "christmas") == .default)
  }
  @Test func christmasHasNineteenLooksInOrder() {
    #expect(ChristmasLook.allCases.map(\.number) == ["A", "1", "1a", "1b", "1c", "2", "2a", "2b", "2c", "3", "3a", "3b", "3c", "4", "5", "6", "7", "8", "9"])
    #expect(Festival.christmas.choices.count == 19)
    #expect(ThemeChoice(raw: "christmas.A") == .christmas(.complete))
    #expect(Festival.christmas.inSeason(month: 12) && Festival.christmas.inSeason(month: 1) && !Festival.christmas.inSeason(month: 7))
  }
  @Test func onlyTheTravellingLooksNeedATimer() {
    #expect(ChristmasLook.train.burstInterval == 600)
    #expect(ChristmasLook.sleigh.burstInterval == 900)
    #expect(ChristmasLook.allCases.filter { $0.burstInterval != nil } == [.complete, .sleigh, .train])
    #expect(ThemeChoice.default.burstInterval == nil)
    // Christmas Complete: the sleigh every 10–15 min, ornaments about every 20 min
    let b = ChristmasLook.complete.bursts
    #expect(b.map(\.kind) == [.sleigh, .ornaments])
    #expect(b[0].interval - b[0].jitter == 600 && b[0].interval + b[0].jitter == 900 && b[1].interval == 1200)
  }
  @Test func liveMotionIsTheFestiveDefaultAndCanBeSwitchedOff() {
    #expect(ThemeMotion.live.ambient && ThemeMotion.live.intervals)
    #expect(!ThemeMotion.calm.ambient && ThemeMotion.calm.intervals)   // the old behaviour: bursts only
    #expect(!ThemeMotion.off.ambient && !ThemeMotion.off.intervals)
    #expect(ThemeChoice.christmas(.c1).festive && !ThemeChoice.everyday(.glow).festive)
    #expect(ChristmasLook.allCases.filter(\.hasHat) == [.complete, .c3, .c3a, .c3b, .c3c])
  }
  @Test func choicePersistsInUserDefaults() {
    let d = UserDefaults(suiteName: "ThemeTests-\(UUID().uuidString)")!
    d.set(ThemeChoice.christmas(.gingerbread).raw, forKey: "theme")
    #expect(ThemeChoice(raw: d.string(forKey: "theme")) == .christmas(.gingerbread))
    d.removeObject(forKey: "theme")
    #expect(ThemeChoice(raw: d.string(forKey: "theme")) == .default)
  }
}

@Suite struct IntervalScheduleTests {
  let on = BurstConditions()
  @Test func firesOncePerIntervalAndRearms() {
    var s = IntervalSchedule(interval: 600)
    s.update(on, now: 0)
    #expect(s.due == 600)
    do { let f = s.fire(now: 100, on); #expect(!f) }          // an early wake-up never plays
    #expect(s.due == 600)
    do { let f = s.fire(now: 600, on); #expect(f) }
    #expect(s.due == 1200)
  }
  @Test(arguments: [
    BurstConditions(displayAsleep: true), BurstConditions(fullScreen: true), BurstConditions(lowPower: true),
    BurstConditions(reduceMotion: true), BurstConditions(hidden: true), BurstConditions(locked: true),
  ])
  func eachConditionPausesTheTimer(_ paused: BurstConditions) {
    var s = IntervalSchedule(interval: 600)
    s.update(on, now: 0)
    s.update(paused, now: 10)
    #expect(s.due == nil)                    // nothing scheduled: no timer at all while paused
    do { let f = s.fire(now: 600, paused); #expect(!f) }
    #expect(s.due == nil)
  }
  @Test func resumingStartsAFreshIntervalWithoutCatchUp() {
    var s = IntervalSchedule(interval: 600)
    s.update(on, now: 0)
    s.update(BurstConditions(displayAsleep: true), now: 100)
    s.update(on, now: 5000)                  // display wakes long after the old due time
    #expect(s.due == 5600)
    do { let f = s.fire(now: 5001, on); #expect(!f) }
  }
  @Test func stayingRunningKeepsTheDueTime() {
    var s = IntervalSchedule(interval: 600)
    s.update(on, now: 0); s.update(on, now: 300)
    #expect(s.due == 600)
  }
  @Test func anEventBurstPushesTheNextIntervalBack() {
    var s = IntervalSchedule(interval: 600)
    s.update(on, now: 0)
    s.played(now: 500)
    #expect(s.due == 1100)
    var p = IntervalSchedule(interval: 600)
    p.played(now: 500)                       // paused: stays paused
    #expect(p.due == nil)
  }
  @Test func twoBurstsNeverShareAMinute() {
    var s = IntervalSchedule(interval: 1200)
    s.update(on, now: 0)
    s.keepClear(of: 1170, gap: 90)          // the sleigh flew at 1170: the ornaments wait until 1260
    #expect(s.due == 1260)
    s.keepClear(of: 100, gap: 90)           // far away: unchanged
    #expect(s.due == 1260)
  }
  @Test func onlyRealEventsMakeAThemePlay() {
    #expect(PopupKind.allCases.filter(\.themeEvent) == [.timerDone, .bluetooth, .accessories])
  }
  @Test func allowsMotionOnlyWithNoPauseCondition() {
    #expect(BurstConditions().allowsMotion)
    #expect(!BurstConditions(lowPower: true, reduceMotion: true).allowsMotion)
  }
}

@Suite struct DecorGeometryTests {
  let closed = ShapeSize(width: 185, height: 32, topRadius: 6, bottomRadius: 12)
  let open = ShapeSize(width: 592, height: 206, topRadius: 14, bottomRadius: 30)
  @Test func edgeFollowsTheIslandOutline() {
    #expect(DecorGeometry.halfWidth(closed) == 86.5)
    #expect(DecorGeometry.edgeY(closed, 0) == 32)
    #expect(DecorGeometry.edgeY(closed, -70) == 32)
    #expect(DecorGeometry.edgeY(closed, 86.5) == 20)   // the corner turns vertical at the side
    #expect(DecorGeometry.edgeY(closed, 90) == nil)
    let walk = DecorGeometry.edgeWalk(open, step: 2)
    #expect(walk.first!.x < -270 && walk.last!.x > 270)
    #expect(walk.allSatisfy { abs(($0.y) - DecorGeometry.edgeY(open, $0.x)!) < 0.01 })
  }
  @Test func anchorsLandOnTheShape() {
    #expect(DecorAnchor.edge(0).point(in: open, menuBar: 32) == CGPoint(x: 0, y: 206))
    let r = DecorAnchor.beside(.right, gap: 6).point(in: closed, menuBar: 37)
    #expect(r.x == 98.5 && r.y == 37)                   // never on the menu bar beside a 32 pt notch
    #expect(DecorAnchor.beside(.left, gap: 6).point(in: closed, menuBar: 24).x == -98.5)
    let c = DecorAnchor.corner(.left).point(in: open, menuBar: 32)
    #expect(c.x < -250 && c.y > 176 && c.y < 206)
  }
  @Test func menuBarStaysClearAtRest() {
    // A sleigh parked right of the notch, partly over the status icons, drops below the menu bar.
    let sleigh = CGRect(x: 95, y: 14, width: 62, height: 24)
    #expect(MenuBarSafety.fit(sleigh, menuBar: 32, half: 92.5) == CGVector(dx: 0, dy: 18))
    // Below the menu bar, or inside the notch: untouched.
    #expect(MenuBarSafety.fit(CGRect(x: 120, y: 40, width: 10, height: 10), menuBar: 32, half: 92.5) == .zero)
    #expect(MenuBarSafety.fit(CGRect(x: -40, y: 0, width: 80, height: 30), menuBar: 32, half: 92.5) == .zero)
    // The hat's rect is an allowed extra over the menu bar.
    let hat = CGRect(x: -126, y: 0, width: 44, height: 34)
    #expect(MenuBarSafety.allowed(width: 400, height: 100, menuBar: 32, half: 92.5, extra: [hat]).last == hat)
  }
  @Test func theHatHangsOffTheLeftCornerAndNeverCoversContent() {
    let p = HatSpot.point(closed)
    #expect(p == CGPoint(x: -DecorGeometry.halfWidth(closed) - 11, y: 0))   // left of the notch: over the menu bar, as designed
    #expect(p.x + 4.5 * HatSpot.scale <= -closed.width / 2)    // the white fur band is fully outside the black
    // Open: the same gap from the side edge, so it doesn't drift away as the island grows.
    #expect(-DecorGeometry.halfWidth(open) - HatSpot.point(open).x == 11)
    // Open: still outside the island's top-left corner (the hat reaches at most 6 pt right of its anchor, into the ear),
    // never over the header row.
    #expect(HatSpot.point(open).x + 6 * HatSpot.scale <= -DecorGeometry.halfWidth(open) + 4)
    #expect(HatSpot.visible(closed) && HatSpot.visible(open))
    #expect(!HatSpot.visible(ShapeSize(width: 285, height: 32, topRadius: 10, bottomRadius: 12)))   // a live activity: tucked away
  }
  @Test func groupsFollowTheirSpotOfTheShape() {
    #expect(DecorGroup.left.anchor(closed, menuBar: 32) == CGPoint(x: -86.5, y: 32))
    #expect(DecorGroup.right.anchor(open, menuBar: 32) == CGPoint(x: 282, y: 206))
    #expect(DecorGroup.centre.anchor(open, menuBar: 32) == CGPoint(x: 0, y: 206))
  }
  @Test func theSleighParksInTheMenuBarOnlyWhenTheGapFits() {
    let fits = SleighPark.spot(closed, menuBar: 32, statusLeft: 200)
    #expect(fits.inMenuBar && fits.point == CGPoint(x: 96.5, y: 27))
    #expect(!SleighPark.spot(closed, menuBar: 32, statusLeft: 140).inMenuBar)   // 96.5 + 53.3 + 6 > 140
    #expect(!SleighPark.spot(closed, menuBar: 32, statusLeft: nil).inMenuBar)
    #expect(SleighPark.spot(open, menuBar: 32, statusLeft: 900).point.y == 57) // tall island: under the menu bar
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let w: [(layer: Int, frame: CGRect)] = [(25, CGRect(x: 1000, y: 0, width: 30, height: 32)), (25, CGRect(x: 960, y: 0, width: 24, height: 32)),
                                            (25, CGRect(x: 300, y: 0, width: 24, height: 32)), (0, CGRect(x: 850, y: 0, width: 500, height: 400))]
    #expect(SleighPark.statusLeft(windows: w, screen: screen, notchMidX: 756, notchRight: 849) == 204)
  }
  @Test func aboutOneSleighFlightInFiveDropsAPresent() {
    let drops = (0..<5000).filter { _ in SleighFlight.dropsPresent() }.count
    #expect((800...1200).contains(drops))
  }
}

@Suite struct SnowSweepTests {
  @Test func gapsOpenWidenAndHeal() {
    var s = SnowSweep(heal: 10)
    s.sweep(x: 20, now: 0)
    #expect(s.holes.count == 1 && s.holes[0].width == 10)
    s.sweep(x: 26, now: 1)                              // touches the gap: widens it
    #expect(s.holes.count == 1 && s.holes[0].width > 10)
    s.sweep(x: -40, now: 1)
    #expect(s.holes.count == 2)
    #expect(s.healedAt == 11)
    #expect(s.width(s.holes[0], at: 11) == 0)
    for i in 0..<30 { s.sweep(x: 20 + CGFloat(i), now: 2) }
    #expect(s.holes.allSatisfy { $0.width <= 34 })     // never a gap wider than a hand's sweep
  }
}

@Suite struct TrainRunTests {
  @Test func aLapAcceleratesCruisesAndBrakesIntoThePark() {
    var r = TrainRun()
    r.plan(now: 0, stopAt: 1, lap: 400)
    #expect(r.phase(0) == 0 && r.phase(r.end) == 1)
    #expect(zip(r.samples, r.samples.dropFirst()).allSatisfy { $0 <= $1 })   // never backwards
    #expect(r.samples.indices.dropFirst().allSatisfy { (r.samples[$0] - r.samples[$0 - 1]) * 400 / TrainRun.dt <= 28.5 })
    #expect(r.end > 14 && r.end < 20)                    // ~400 pt at 28 pt/s plus speeding up and braking
  }
  @Test func replanningKeepsPositionAndSpeed() {
    var r = TrainRun()
    r.plan(now: 0, stopAt: 50, lap: 300, horizon: 30)  // hovered: keeps going
    let p = r.phase(10), v = r.speed(10)
    r.plan(now: 10, stopAt: (p + 0.05).rounded(.up), lap: 300)   // the pointer left: finish this lap only
    #expect(abs(r.phase(10) - p) < 1e-9)
    #expect(abs(r.speed(10) - v) < 0.01)
    #expect(r.phase(r.end) == (p + 0.05).rounded(.up))
  }
}

/// An external display without a notch (Show: the rest pill; Only on hover: nothing at rest), next to the 14-inch notch.
@Suite struct PillDecorTests {
  let notch = IslandLayout(screen: ScreenInfo(id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 949),
                                              safeAreaTop: 32, auxLeftWidth: 663.5, auxRightWidth: 663.5, isBuiltin: true))
  func pill(_ show: Bool = true) -> IslandLayout {
    IslandLayout(screen: ScreenInfo(id: 4, frame: CGRect(x: -955, y: 982, width: 3440, height: 1440), visibleFrame: CGRect(x: -955, y: 982, width: 3440, height: 1410),
                                    safeAreaTop: 0, auxLeftWidth: nil, auxRightWidth: nil, isBuiltin: false), config: IslandConfig(restPill: show))
  }
  /// The drawn side edge, read off the outline itself (black just inside, nothing just outside), at mid-height.
  func visibleHalf(_ s: ShapeSize) -> CGFloat {
    let p = islandPath(in: CGRect(x: -s.width / 2, y: 0, width: s.width, height: s.height), top: s.topRadius, bottom: s.bottomRadius)
    let half = DecorGeometry.halfWidth(s), y = s.height / 2
    #expect(p.contains(CGPoint(x: -half + 0.25, y: y)) && !p.contains(CGPoint(x: -half - 0.25, y: y)))
    return half
  }
  @Test func hatAndSleighHugThePillButClearTheCameraHousing() {
    for l in [pill(), pill(false), notch] {
      for st in [IslandState.closed, .peek, .open, .wing] where l.shape(st).width > 0 {
        let s = l.shape(st), half = visibleHalf(s)
        let hat = DecorGroup.hat.anchor(s, menuBar: 30, notch: l.hasNotch), park = DecorGroup.park.anchor(s, menuBar: 30, notch: l.hasNotch)
        if l.hasNotch {   // beside the hardware notch: the housing hides anything closer
          #expect(-hat.x - half == 11 && park.x - half == 10)
        } else {          // a drawn pill: the fur band's right edge touches the side edge; the sleigh's tail 4 pt off it
          #expect(abs(hat.x + 4.5 * HatSpot.scale + half) < 0.001 && park.x - half == 4)
        }
      }
    }
  }
  @Test func decorationsSitOnThePillsBottomEdge() {
    let l = pill(), closed = l.shape(.closed)
    #expect(l.pill && closed.height == 30 && closed.height == l.core.height)   // the 30 pt menu bar of the external display
    #expect(DecorGroup.left.anchor(closed, menuBar: 30).y == 30 && DecorGroup.centre.anchor(closed, menuBar: 30).y == 30)
    #expect(DecorGeometry.edgeY(closed, 0) == 30)
    #expect(DecorGroup.hat.anchor(closed, menuBar: 30).y == 0)
  }
  @Test func restingShapesRepaintBeforeTheMorph() {
    let l = pill(), closed = l.shape(.closed), open = l.shape(.open)
    // Closing from open: the pill's pictures ride the collapse (open's pictures would clip at the centre line).
    #expect(DecorRepaint.before(.closed, closed, built: open))
    #expect(DecorRepaint.before(.open, open, built: closed))
    #expect(DecorRepaint.before(.wing, l.wingShape(side: 120), built: closed))
    #expect(!DecorRepaint.before(.peek, l.shape(.peek), built: closed))   // the swell rides the resting pictures
    #expect(!DecorRepaint.before(.closed, closed, built: closed))
    #expect(!DecorRepaint.before(.closed, pill(false).shape(.closed), built: open))   // Only on hover: nothing drawn at rest
  }
}
