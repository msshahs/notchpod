import CoreGraphics
import Testing
@testable import NotchpodCore

// A 14-inch MacBook Pro (1512 x 982 pt "looks like"), notch ~ 185 x 32 pt.
let mbp = ScreenInfo(id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 950),
                     safeAreaTop: 32, auxLeftWidth: 663.5, auxRightWidth: 663.5, isBuiltin: true)
// External 27-inch to the right, no notch, 25 pt menu bar.
let ext = ScreenInfo(id: 2, frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440), visibleFrame: CGRect(x: 1512, y: 0, width: 2560, height: 1415),
                     safeAreaTop: 0, auxLeftWidth: nil, auxRightWidth: nil, isBuiltin: false)

@Suite struct GeometryTests {
  @Test func notchRectFromAuxAreas() {
    let n = mbp.notchRect!
    #expect(n.width == 185 && n.height == 32)
    #expect(n.midX == 756 && n.maxY == 982)
  }
  @Test func strictNotchCheck() {
    var s = mbp; s.safeAreaTop = 0
    #expect(s.notchRect == nil)                     // insets gone (e.g. scaled mode) => no notch
    s = mbp; s.auxRightWidth = 0
    #expect(s.notchRect == nil)
    #expect(ext.notchRect == nil)
  }
  @Test func closedShapeNeverWiderThanNotch() {
    let l = IslandLayout(screen: mbp)
    #expect(l.hasNotch)
    #expect(l.shape(.closed).width == 185)
    #expect(l.windowFrame(.closed) == CGRect(x: 663.5, y: 950, width: 185, height: 32))
  }
  @Test func statesGrowInOrderAndStayCentred() {
    let l = IslandLayout(screen: mbp)
    let w = [IslandState.closed, .peek, .wing, .open].map { l.shape($0).width }
    #expect(w == w.sorted())
    for s in [IslandState.closed, .peek, .wing, .open] {
      let f = l.windowFrame(s)
      #expect(f.midX == 756)
      #expect(f.maxY == 982)                         // always glued to the top edge
    }
    #expect(l.windowFrame(.open).width == 2 * IslandLayout.wingWidth + 185 + 2 * IslandLayout.shadowPad)
  }
  @Test func fallbackOnScreenWithoutNotch() {
    let l = IslandLayout(screen: ext)
    #expect(!l.hasNotch)
    #expect(l.shape(.closed).width == 0)             // nothing drawn at rest
    #expect(l.windowFrame(.closed).size == CGSize(width: 200, height: 25))  // invisible hover strip (menu bar high)
    #expect(l.core.height == 25 && l.core.midX == 1512 + 1280)
    var hidden = ext; hidden.visibleFrame = ext.frame  // menu bar auto-hidden
    #expect(IslandLayout(screen: hidden).core.height == IslandLayout.fallbackHeight)
  }
  @Test func restSizePerNotchAndMode() {
    // (screen, Settings › Displays mode) -> closed shape and hover target. The app passes restPill = (mode == .show).
    for mode in [DisplayMode.show, .hoverOnly] {
      let notched = IslandLayout(screen: mbp, config: IslandConfig(restPill: mode == .show))
      #expect(notched.shape(.closed).width == 185 && notched.hotSize == CGSize(width: 185, height: 32))   // the notch either way
      let l = IslandLayout(screen: ext, config: IslandConfig(restPill: mode == .show))
      if mode == .show {
        // Notch proportions (185×32) at the 25 pt menu bar, top-centred; it is its own hover target.
        #expect(l.pill && l.shape(.closed).width == 145 && l.shape(.closed).height == 25)
        #expect(l.hotSize == CGSize(width: 145, height: 25) && l.core.midX == 1512 + 1280 && l.core.maxY == 1440)
        #expect(l.windowFrame(.closed).size == CGSize(width: 145, height: 25))
        #expect(l.shape(.peek).width > l.shape(.closed).width)
      } else {
        #expect(!l.pill && l.shape(.closed).width == 0 && l.hotSize == CGSize(width: 200, height: 6))   // nothing at rest
      }
    }
    // Apple's island owns the built-in notch spot: never a pill there.
    #expect(!IslandLayout(screen: mbp, config: IslandConfig(islandMac: true, restPill: true)).pill)
  }
  @Test func homeScreenChoice() {
    #expect(homeScreen([ext, mbp]) == mbp)   // built-in notch wins even if not first
    #expect(homeScreen([ext]) == ext)        // clamshell: menu-bar screen
    #expect(homeScreen([]) == nil)
  }
}

@Suite struct DisplayTests {
  let both = [ext, mbp]
  func mode(_ s: ScreenInfo, _ stored: [String: DisplayMode] = [:], legacy: Bool? = nil, among: [ScreenInfo]? = nil) -> DisplayMode {
    DisplayMode.resolve(s, among: among ?? both, stored: stored, legacyAllDisplays: legacy)
  }
  @Test func unknownDisplayDefaults() {
    #expect(mode(mbp) == .show)                // built-in shows
    #expect(mode(ext) == .hoverOnly)           // a new external: nothing at rest, hover opens
    #expect(mode(ext, among: [ext]) == .show)  // clamshell: the only screen shows
    #expect(ext.uuid == "2")                   // no UUID from the system: the id stands in
  }
  @Test func migrationFromAllDisplays() {
    #expect(mode(ext, legacy: true) == .hoverOnly && mode(mbp, legacy: true) == .show)
    #expect(mode(ext, legacy: false) == .off && mode(mbp, legacy: false) == .show)
    #expect(mode(ext, legacy: false, among: [ext]) == .show)   // clamshell kept its island
  }
  @Test func storedChoiceWins() {
    #expect(mode(ext, ["2": .show], legacy: false) == .show)
    #expect(mode(mbp, ["1": .off]) == .off)
    #expect(mode(ext, ["other": .off]) == .hoverOnly)
  }
  @Test func hoverOnlyState() {
    #expect(DisplayMode.show.liveActivity(quiet: false))
    #expect(!DisplayMode.show.liveActivity(quiet: true))
    #expect(!DisplayMode.hoverOnly.liveActivity(quiet: false))   // nothing at rest
    // At rest it stays closed (nothing drawn without a notch); hover still peeks and opens; a pop-up still shows.
    #expect(displayedState(hover: .closed, wingActive: false, compactActive: false) == .closed)
    #expect(IslandLayout(screen: ext).shape(.closed).width == 0)
    #expect(displayedState(hover: .open, wingActive: false) == .open)
    #expect(displayedState(hover: .closed, wingActive: true) == .wing)
  }
  @Test func popupRouting() {
    let isl = [PopupTarget.Island(frame: mbp.frame, isBuiltin: true, mode: .show),
               PopupTarget.Island(frame: ext.frame, isBuiltin: false, mode: .hoverOnly)]
    let onExt = CGPoint(x: 2000, y: 1440), onMbp = CGPoint(x: 756, y: 982)   // the very top edge counts
    #expect(PopupTarget.activeDisplay.targets(isl, pointer: onExt) == [1])   // hover-only islands take pop-ups
    #expect(PopupTarget.activeDisplay.targets(isl, pointer: onMbp) == [0])
    #expect(PopupTarget.activeDisplay.targets(isl, pointer: CGPoint(x: -500, y: 0)) == [0])   // off display: first Show island
    #expect(PopupTarget.everyDisplay.targets(isl, pointer: onMbp) == [0, 1])
    #expect(PopupTarget.builtInOnly.targets(isl, pointer: onExt) == [0])
    #expect(PopupTarget.builtInOnly.targets([isl[1]], pointer: onMbp) == [0])   // built-in off: falls back
    #expect(PopupTarget.activeDisplay.targets([], pointer: onMbp).isEmpty)
  }
}

@Suite struct HoverTests {
  @Test func dwellThenPeekThenOpen() {
    var m = HoverMachine()
    let d1 = m.handle(.enter)!
    #expect(m.state == .closed && d1.seconds == HoverMachine.peekDwell)
    let d2 = m.handle(.delayFired(d1.token))!
    #expect(m.state == .peek && d2.seconds == HoverMachine.openDwell)
    #expect(m.handle(.delayFired(d2.token)) == nil)
    #expect(m.state == .open)
  }
  @Test func passByNeverOpens() {
    var m = HoverMachine()
    let d = m.handle(.enter)!
    _ = m.handle(.exit)
    #expect(m.handle(.delayFired(d.token)) == nil)   // stale token ignored
    #expect(m.state == .closed)
  }
  @Test func leavingPeekClosesAtOnce() {
    var m = HoverMachine()
    let d = m.handle(.enter)!; _ = m.handle(.delayFired(d.token))
    _ = m.handle(.exit)
    #expect(m.state == .closed)
  }
  @Test func closeGraceAndReentry() {
    var m = HoverMachine(); _ = m.handle(.enter); _ = m.handle(.click)
    #expect(m.state == .open)
    let g = m.handle(.exit)!
    #expect(g.seconds == HoverMachine.closeGrace)
    #expect(m.handle(.enter) == nil)                  // back inside cancels
    #expect(m.handle(.delayFired(g.token)) == nil && m.state == .open)
    let g2 = m.handle(.exit)!
    _ = m.handle(.delayFired(g2.token))
    #expect(m.state == .closed)
  }
  @Test func clickOnlyMode() {
    var m = HoverMachine(openOnHover: false)
    #expect(m.handle(.enter) == nil && m.state == .closed)
    _ = m.handle(.click)
    #expect(m.state == .open)
  }
  @Test func swipesOpenAndClose() {
    var m = HoverMachine()
    _ = m.handle(.swipeOpen); #expect(m.state == .open)
    _ = m.handle(.swipeClose); #expect(m.state == .closed)
    #expect(m.handle(.swipeClose) == nil)
  }
  @Test func resetClosesAndForgetsPending() {
    var m = HoverMachine(); let d = m.handle(.enter)!
    m.reset()
    #expect(m.handle(.delayFired(d.token)) == nil && m.state == .closed && !m.inside)
  }
  @Test func displayedStatePriority() {
    #expect(displayedState(hover: .open, wingActive: true) == .open)
    #expect(displayedState(hover: .peek, wingActive: true) == .wing)
    #expect(displayedState(hover: .closed, wingActive: false) == .closed)
  }
}

@Suite struct GestureTests {
  func run(_ r: inout SwipeRecognizer, _ steps: [(Double, Double)], inverted: Bool = true) -> [Swipe] {
    var out: [Swipe] = []
    if let s = r.feed(deltaX: 0, deltaY: 0, phase: .began, inverted: inverted, precise: true) { out.append(s) }
    for (x, y) in steps { if let s = r.feed(deltaX: x, deltaY: y, phase: .changed, inverted: inverted, precise: true) { out.append(s) } }
    if let s = r.feed(deltaX: 0, deltaY: 0, phase: .ended, inverted: inverted, precise: true) { out.append(s) }
    return out
  }
  @Test func naturalScrollingFingersDownIsDown() {
    var r = SwipeRecognizer()
    #expect(run(&r, Array(repeating: (0, 6), count: 10)) == [.down])   // fires once, not 10 times
  }
  @Test func classicScrollingIsNormalised() {
    var r = SwipeRecognizer()
    #expect(run(&r, Array(repeating: (0, -6), count: 10), inverted: false) == [.down])
  }
  @Test func horizontalSkip() {   // fingers right (natural scrolling: scrollingDeltaX < 0) = .right = next
    var r = SwipeRecognizer()
    #expect(run(&r, Array(repeating: (-8, 1), count: 5)) == [.right])
    #expect(run(&r, Array(repeating: (8, 0), count: 5)) == [.left])
    #expect(run(&r, Array(repeating: (8, 0), count: 5), inverted: false) == [.right])
  }
  @Test func horizontalFixKeepsVertical() {
    var r = SwipeRecognizer()
    #expect(run(&r, Array(repeating: (0, 6), count: 10)) == [.down])
    #expect(run(&r, Array(repeating: (0, -6), count: 10)) == [.up])
  }
  @Test func diagonalAndTinyMovesIgnored() {
    var r = SwipeRecognizer()
    #expect(run(&r, Array(repeating: (5, 5), count: 10)).isEmpty)
    #expect(run(&r, [(0, 3), (0, 3)]).isEmpty)
  }
  @Test func momentumNeverFires() {
    var r = SwipeRecognizer()
    #expect(r.feed(deltaX: 0, deltaY: 90, phase: .momentum, inverted: true, precise: true) == nil)
  }
  @Test func wheelMouseOneNotch() {
    var r = SwipeRecognizer()
    #expect(r.feed(deltaX: 0, deltaY: -1, phase: .none, inverted: false, precise: false) == .down)
    #expect(r.feed(deltaX: 0, deltaY: 1, phase: .none, inverted: false, precise: false) == .up)
  }
}

@Suite struct SelfHealTests {
  @Test func everyTriggerHasAResponse() {
    for t in SelfHeal.Trigger.allCases { _ = SelfHeal.response(to: t) }
    #expect(SelfHeal.response(to: .didWake) == .rebuild(debounce: 0.3, recheck: 1.0))
    #expect(SelfHeal.response(to: .unlocked) == .rebuild(debounce: 0.3, recheck: 1.0))
    #expect(SelfHeal.response(to: .screenParametersChanged) == .rebuild(debounce: 0.3, recheck: 1.0))
    #expect(SelfHeal.response(to: .willSleep) == .pause)
    #expect(SelfHeal.response(to: .locked) == .pause)
    #expect(SelfHeal.response(to: .spaceChanged) == .ignore)
  }
  @Test func healthyPanelsNeedNothing() {
    let l = IslandLayout(screen: mbp)
    #expect(!SelfHeal.needsRebuild(expected: [l], closedPanels: [.init(displayID: 1, frame: l.panelFrame, isVisible: true)]))
  }
  @Test func detectsVanishedMovedOrMissingPanels() {
    let l = IslandLayout(screen: mbp), f = l.panelFrame
    #expect(SelfHeal.needsRebuild(expected: [l], closedPanels: [.init(displayID: 1, frame: f, isVisible: false)]))  // ordered out on wake
    #expect(SelfHeal.needsRebuild(expected: [l], closedPanels: [.init(displayID: 1, frame: f.offsetBy(dx: 0, dy: -40), isVisible: true)]))
    #expect(SelfHeal.needsRebuild(expected: [l], closedPanels: []))
    #expect(SelfHeal.needsRebuild(expected: [l, IslandLayout(screen: ext)], closedPanels: [.init(displayID: 1, frame: f, isVisible: true)]))
    #expect(SelfHeal.needsRebuild(expected: [l], closedPanels: [.init(displayID: 9, frame: f, isVisible: true)]))  // display ID changed
  }
}

@Suite struct WingTests {
  let batt: [String: Any] = ["Type": "InternalBattery", "Current Capacity": 87, "Max Capacity": 100,
                             "Power Source State": "AC Power", "Is Charging": true, "Is Charged": false]
  @Test func parsesBattery() {
    let p = PowerSnapshot(descriptions: [batt])!
    #expect(p == PowerSnapshot(onAC: true, charging: true, charged: false, percent: 87))
    #expect(PowerSnapshot(descriptions: [["Type": "UPS"]]) == nil)   // desktop Mac: no battery UI
    #expect(PowerSnapshot(descriptions: []) == nil)
  }
  @Test func powerTransitions() {
    let bat80 = PowerSnapshot(onAC: false, charging: false, charged: false, percent: 80)
    let ac80 = PowerSnapshot(onAC: true, charging: true, charged: false, percent: 80)
    #expect(PowerSnapshot.wing(from: nil, to: ac80) == nil)
    #expect(PowerSnapshot.wing(from: bat80, to: ac80)?.label == "Charging")
    #expect(PowerSnapshot.wing(from: bat80, to: ac80)?.value == "80 %")
    #expect(PowerSnapshot.wing(from: ac80, to: bat80)?.label == "On battery")
    #expect(PowerSnapshot.wing(from: ac80, to: PowerSnapshot(onAC: true, charging: false, charged: true, percent: 100))?.label == "Charged")
    #expect(PowerSnapshot.wing(from: bat80, to: PowerSnapshot(onAC: false, charging: false, charged: false, percent: 20))?.label == "Low battery")
    #expect(PowerSnapshot.wing(from: PowerSnapshot(onAC: false, charging: false, charged: false, percent: 11),
                               to: PowerSnapshot(onAC: false, charging: false, charged: false, percent: 10))?.tint == .red)
    #expect(PowerSnapshot.wing(from: bat80, to: PowerSnapshot(onAC: false, charging: false, charged: false, percent: 79)) == nil)
  }
  @Test func volume() {
    let a = VolumeReading(scalar: 0.5, muted: false)
    #expect(VolumeReading.wing(from: nil, to: a) == nil)
    #expect(VolumeReading.wing(from: a, to: a) == nil)                          // per-channel duplicate callbacks
    #expect(VolumeReading.wing(from: a, to: .init(scalar: 0.5625, muted: false))?.value == "56 %")
    #expect(VolumeReading.wing(from: a, to: .init(scalar: 0.5, muted: true))?.value == "Muted")
    #expect(VolumeReading.wing(from: a, to: .init(scalar: 0.9, muted: false))?.symbol == "speaker.wave.3.fill")
  }
  @Test func bluetooth() {
    #expect(BluetoothKind(major: 0x04, minor: 0x06) == .headphones)
    #expect(BluetoothKind(major: 0x05, minor: 0x10) == .keyboard)
    #expect(BluetoothKind(major: 0x05, minor: 0x20) == .mouse)
    #expect(BluetoothKind(major: 0x05, minor: 0x02) == .gamepad)
    let w = bluetoothWing(name: "Alex's AirPods Pro", kind: .headphones, connected: true)
    #expect(w.symbol == "airpods.pro" && w.value == "Connected" && w.label.count <= 12 && w.level == nil && w.ringFrom == nil)
    #expect(bluetoothWing(name: "MX Keys", kind: .keyboard, connected: false).value == "Disconnected")
  }
  @Test func appleAudioModel() {
    // Product ID wins over the name (renamed devices); Apple's vendor ID is required for it.
    #expect(bluetoothWing(name: "Kitchen", kind: .headphones, connected: true, vendorID: 0x4C, productID: 0x2024).symbol == "airpods.pro")
    #expect(bluetoothWing(name: "AirPods Pro", kind: .headphones, connected: true, vendorID: 0x4C, productID: 0x201F).symbol == "airpods.max")
    #expect(bluetoothWing(name: "Kitchen", kind: .headphones, connected: true, vendorID: 0x05AC, productID: 0x2024).symbol == "headphones")
    #expect(AppleAudio.symbol(vendorID: 0x4C, productID: 0x2019, name: "") == "airpods.gen4")
    #expect(AppleAudio.symbol(vendorID: 0x4C, productID: 0x2013, name: "") == "airpods.gen3")
    #expect(AppleAudio.symbol(vendorID: 0x4C, productID: 0x2012, name: "") == "beats.fit.pro")
    #expect(AppleAudio.symbol(vendorID: 0x4C, productID: 0x201D, name: "") == "beats.powerbeats.pro.2")
    // Unknown ID: the name, then nothing (the caller uses the device class symbol).
    #expect(AppleAudio.symbol(vendorID: 0x4C, productID: 0x2FFF, name: "My AirPods Max") == "airpods.max")
    #expect(AppleAudio.symbol(vendorID: nil, productID: nil, name: "AirPods") == "airpods")
    #expect(AppleAudio.symbol(vendorID: 0x4C, productID: 0x0323, name: "Magic Mouse") == nil)
  }
  @Test func audioBattery() {
    let b = AudioBattery(left: 80, right: 75, caseLevel: 66, single: 0)
    let w = b.wing(name: "AirPods Pro", symbol: "airpods.pro")!
    #expect(w.value == "L 80 · R 75" && w.label == "Case 66 %" && w.level == 0.75 && w.ringFrom == 0 && w.tint == .green && w.kind == .bluetooth)
    #expect(AudioBattery(left: 90, right: 90, caseLevel: 0, single: 0).wing(name: "AirPods", symbol: "airpods")?.value == "90 %")
    #expect(AudioBattery(left: 90, right: 90, caseLevel: 0, single: 0).wing(name: "AirPods", symbol: "airpods")?.label == "AirPods")
    #expect(AudioBattery(left: 0, right: 15, caseLevel: 50, single: 0).wing(name: "x", symbol: "airpods")?.value == "R 15 %")
    #expect(AudioBattery(left: 0, right: 15, caseLevel: 50, single: 0).wing(name: "x", symbol: "airpods")?.tint == .orange)
    #expect(AudioBattery(left: 0, right: 0, caseLevel: 0, single: 8).wing(name: "AirPods Max", symbol: "airpods.max")?.tint == .red)
    // No earbud or headphone level (only the case, nothing, or out-of-range values): no battery pop-up, no ring.
    #expect(AudioBattery(left: 0, right: 0, caseLevel: 66, single: 0).wing(name: "x", symbol: "airpods") == nil)
    #expect(AudioBattery(left: 0, right: 0, caseLevel: 0, single: 0).lowest == nil)
    #expect(AudioBattery(left: 255, right: 0, caseLevel: 0, single: 0).lowest == nil)
    #expect(w.seconds > AudioBattery.recheck + 0.5)   // the re-read lands while the pop-up is still up
  }
  @Test func lateReadingUpdatesInPlaceNeverPopsUp() {
    let stale = AudioBattery(left: 100, right: 100, caseLevel: 66, single: 0).wing(name: "AirPods Pro", symbol: "airpods.pro")!
    let fresh = AudioBattery(left: 80, right: 75, caseLevel: 60, single: 0).wing(name: "AirPods Pro", symbol: "airpods.pro")!
    // Still on screen: replaced in place, the ring runs from the old level to the new one.
    let u = Wing.inPlace(shown: stale, original: stale, with: fresh)
    #expect(u?.value == "L 80 · R 75" && u?.label == "Case 60 %" && u?.ringFrom == 1.0 && u?.level == 0.75)
    // "Connected" (no data yet) → battery: the ring grows from empty.
    let plain = bluetoothWing(name: "AirPods Pro", kind: .headphones, connected: true)
    #expect(Wing.inPlace(shown: plain, original: plain, with: fresh)?.ringFrom == 0)
    // Gone, or another pop-up took its place: nothing (no second pop-up).
    #expect(Wing.inPlace(shown: nil, original: stale, with: fresh) == nil)
    #expect(Wing.inPlace(shown: focusWing(on: true), original: stale, with: fresh) == nil)
  }
  @Test func nowPlaying() {
    let info: [AnyHashable: Any] = ["Player State": "Playing", "Name": "Song", "Artist": "Band"]
    let n = NowPlaying(userInfo: info, source: "Music")!
    #expect(n.playing && n.title == "Song")
    #expect(NowPlaying(userInfo: nil, source: "Music") == nil)               // userInfo stripped => nothing
    #expect(NowPlaying.wing(from: nil, to: n)?.symbol == "play.fill")
    #expect(NowPlaying.wing(from: n, to: n) == nil)
  }
  @Test func motionResolution() {
    #expect(Motion.resolve(Motion.grow, style: .spring, reduceMotion: false, lowPower: false) == .spring(Motion.grow))
    #expect(Motion.resolve(Motion.grow, style: .spring, reduceMotion: true, lowPower: false) == .fade(Motion.fade))
    #expect(Motion.resolve(Motion.grow, style: .spring, reduceMotion: false, lowPower: true) == .fade(Motion.fade))
    #expect(Motion.resolve(Motion.grow, style: .off, reduceMotion: false, lowPower: false) == .none)
    #expect(!Motion.rich(style: .simple, reduceMotion: false, lowPower: false))
    #expect(!Motion.rich(style: .spring, reduceMotion: true, lowPower: false))   // Reduce Motion = fade only: no blur, squash, split
    #expect(Motion.rich(style: .spring, reduceMotion: false, lowPower: false))
  }
  @Test func motionTimingTargets() {
    // iPhone-style: growth 0.34 s with a small bounce, no bounce when shrinking, swell unchanged (Atoll-measured).
    #expect(Motion.grow == SpringToken(0.34, 0.18) && Motion.collapse == SpringToken(0.28, 0) && Motion.squash == SpringToken(0.10, 0))
    #expect(Motion.bubble == SpringToken(0.42, 0.25) && Motion.grow.bounce < 0.4 && Motion.bubble.bounce < 0.4)   // HIG: avoid > 0.4
    #expect((0.18...0.26).contains(Motion.press.duration) && Motion.press.bounce == 0)
    #expect(HoverMachine.openDwell >= Motion.press.duration)
    // Content sharpens in from 40 % of the shell's last step and is done soon after the shell lands.
    let open = Motion.plan(from: .peek, to: .open, swap: false)
    #expect(open == [Motion.Step(.target, Motion.grow)])
    let r = Motion.resolve(Motion.grow, style: .spring, reduceMotion: false, lowPower: false)
    #expect(Motion.contentDelay(open, r) == Motion.grow.duration * Motion.contentStart)
    #expect(Motion.contentDelay(open, r) + Motion.contentIn <= Motion.grow.duration * 1.25)
    #expect(Motion.contentDelay(open, .none) == 0)
  }
  @Test func motionPlans() {
    // Two-step collapse: open → notch, then sideways into the live activity, never straight there.
    let c = Motion.plan(from: .open, to: .compact, swap: false)
    #expect(c.map(\.outline) == [.closed, .target] && c[0].token == Motion.collapse && c[1].start == Motion.collapseHandoff)
    #expect(Motion.plan(from: .open, to: .closed, swap: false) == [Motion.Step(.target, Motion.collapse)])
    // A swap: old content out, squash, then grow to the new width.
    let s = Motion.plan(from: .compact, to: .wing, swap: true)
    #expect(s.map(\.outline) == [.squashed, .target] && s[0].start == Motion.swapOut && s[1].start > s[0].start)
    #expect(Motion.plan(from: .wing, to: .wing, swap: false) == [Motion.Step(.target, Motion.grow)])   // resize, same content
    #expect(Motion.plan(from: .closed, to: .peek, swap: false) == [Motion.Step(.target, Motion.press)])
    #expect(Motion.plan(from: .wing, to: .closed, swap: false) == [Motion.Step(.target, Motion.collapse)])
    // Each later step starts before the one before it can have settled (a spring settles after its perceptual
    // duration), so the shell never pauses on an in-between outline.
    for p in [c, s] { for (a, b) in zip(p, p.dropFirst()) { #expect(b.start - a.start <= a.token.duration) } }
    let squashed = IslandLayout(screen: mbp).squashed(IslandLayout(screen: mbp).compactShape(side: 50))
    #expect(squashed.width == (285 * Motion.squashFactor).rounded() && squashed.width >= 185)
  }
}

@Suite struct PanelTests {
  @Test func fixedPanelHoldsEveryState() {
    let l = IslandLayout(screen: mbp), p = l.panelFrame
    // The open island with its shadow, or the widest swollen pill plus the second activity's bubble, whichever is wider.
    let bubbleReach = 2 * IslandLayout.wingWidth + 185 + 2 * (IslandLayout.swellOutset + 10) - 20 + 2 * (IslandLayout.bubbleGap + 32)
    #expect(p.size == CGSize(width: max(2 * IslandLayout.wingWidth + 185 + 2 * IslandLayout.shadowPad, bubbleReach), height: 150 + IslandLayout.shadowPad))
    #expect(p.midX == 756 && p.maxY == 982)
    for s in IslandState.allCases {
      #expect(p.contains(l.windowFrame(s)))
      let r = l.shapeRect(s)
      #expect(r.midX == p.width / 2 && r.maxY == p.height)            // top-centred in the panel
      #expect(l.path(s).boundingBoxOfPath.size == r.size)
    }
    #expect(IslandLayout(screen: ext).panelFrame.width >= l.windowFrame(.closed).width)
  }
  @Test func pathsInterpolate() {
    // Core Animation springs a path point by point: every state must give the same element sequence.
    func kinds(_ p: CGPath) -> [CGPathElementType] { var k: [CGPathElementType] = []; p.applyWithBlock { k.append($0.pointee.type) }; return k }
    for layout in [IslandLayout(screen: mbp), IslandLayout(screen: ext)] {
      let k = [IslandState.closed, .peek, .wing, .open].map { kinds(layout.path($0)) }
      #expect(k.allSatisfy { $0 == k[0] } && k[0].count == 9)
    }
  }
}

#if DEBUG
@Suite struct FrameStatsTests {
  @Test func steady120() {
    let t = (0...36).map { Double($0) / 120 }
    let s = FrameStats(timestamps: t)!
    #expect(s.frames == 37 && abs(s.duration - 0.3) < 1e-9 && abs(s.fps - 120) < 1e-6)
    #expect(abs(s.maxGap - 1.0 / 120) < 1e-9 && s.isSmooth(displayInterval: 1.0 / 120))
  }
  @Test func oneDroppedFrameFails() {
    var t = (0...40).map { Double($0) / 120 }
    t.remove(at: 10)                                                  // one missed vsync = 16.7 ms gap
    let s = FrameStats(timestamps: t)!
    #expect(abs(s.maxGap - 2.0 / 120) < 1e-9 && !s.isSmooth(displayInterval: 1.0 / 120))
    #expect(abs(s.p95 - 1.0 / 120) < 1e-9)                            // 1 long gap in 39 stays out of p95
    #expect(FrameStats(timestamps: [1]) == nil && FrameStats(timestamps: []) == nil)
  }
}
#endif
