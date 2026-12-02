import CoreGraphics
import Foundation
import Testing
@testable import NotchpodCore

@Suite struct LiveArrangeTests {
  @Test func newcomerBudsOffIntoTheBubble() {
    var p = LivePair.arrange([.music], previous: .none)
    #expect(p == LivePair(main: .music))
    // A timer starts while music plays: music keeps the pill, the timer goes to the bubble (no jump).
    p = LivePair.arrange([.timer, .music], previous: p)
    #expect(p == LivePair(main: .music, bubble: .timer))
    // The music stops: the bubble merges back and takes the pill.
    p = LivePair.arrange([.timer], previous: p)
    #expect(p == LivePair(main: .timer))
  }
  @Test func bothAtOnceFollowPriority() {
    #expect(LivePair.arrange([.timer, .download], previous: .none) == LivePair(main: .timer, bubble: .download))
    #expect(LivePair.arrange([.agent, .music], previous: .none) == LivePair(main: .agent, bubble: .music))
  }
  @Test func urgentTakesThePill() {
    let p = LivePair(main: .music, bubble: .agent)
    #expect(LivePair.arrange([.agent, .music], urgent: .agent, previous: p) == LivePair(main: .agent, bubble: .music))
    #expect(LivePair.arrange([.timer, .music], urgent: .timer, previous: LivePair(main: .music, bubble: .timer)) == LivePair(main: .timer, bubble: .music))
  }
  @Test func bubbleStaysPutAndNeverShowsText() {
    // A third activity doesn't push the bubble's one out.
    let p = LivePair.arrange([.timer, .download, .music], previous: LivePair(main: .music, bubble: .download))
    #expect(p == LivePair(main: .music, bubble: .download))
    // The next event needs its text: never in the bubble.
    #expect(LivePair.arrange([.music, .calendar], previous: .none) == LivePair(main: .music))
    #expect(LivePair.arrange([], previous: p) == .none)
    #expect(p.single == LivePair(main: .music))
  }
  @Test func bubbleGeometry() {
    let l = IslandLayout(screen: mbp), p = l.panelFrame
    let pill = l.shapeRect(.compact), b = l.bubbleRect(side: IslandLayout.compactWing)
    #expect(b.width == l.core.height && b.height == l.core.height && b.maxY == p.height)
    #expect(b.minX == pill.maxX + IslandLayout.bubbleGap)
    // The panel (fixed for its life) holds the bubble beside the widest swollen pill.
    let far = l.bubbleRect(side: IslandLayout.wingWidth, swollen: true)
    #expect(far.maxX <= p.width && far.minX > l.bubbleRect(side: IslandLayout.wingWidth).minX)
    // It starts tucked inside the pill's right end, hidden behind black.
    let t = l.bubbleTuck(pillWidth: pill.width)
    #expect(t.maxX == pill.maxX && t.minX > pill.minX)
    // Same on a notchless pill display.
    let ext = IslandLayout(screen: ScreenInfo(id: 2, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1050),
                                              safeAreaTop: 0, auxLeftWidth: nil, auxRightWidth: nil, isBuiltin: false), config: IslandConfig(restPill: true))
    #expect(ext.bubbleRect(side: 50).height == ext.core.height && ext.bubbleRect(side: 150, swollen: true).maxX <= ext.panelFrame.width)
  }
  @Test func springCurveMatchesCoreAnimation() {
    #expect(springProgress(0, Motion.grow) == 0)
    #expect(abs(springProgress(2, Motion.grow) - 1) < 0.001)
    #expect(springProgress(0.2, Motion.bubble) > springProgress(0.2, SpringToken(0.42, 0)))   // bouncier = ahead early
    #expect((0...1.3).contains(springProgress(0.3, Motion.bubble)))
  }
  @Test func neckPinchesToNothing() {
    let l = IslandLayout(screen: mbp)
    #expect(l.neckPath(from: 300, to: 340, n: 0).boundingBox.height < 0.01)
    #expect(l.neckPath(from: 300, to: 340, n: 1).boundingBox.height >= l.core.height - 6)
  }
}

@Suite struct AccessoryTests {
  @Test func kindFromName() {
    #expect(AccessoryKind(name: "Magic Mouse") == .magicMouse && AccessoryKind(name: "Anna's Magic Mouse") == .magicMouse)
    #expect(AccessoryKind(name: "Magic Keyboard with Touch ID") == .keyboard && AccessoryKind(name: "Magic Trackpad") == .trackpad)
    #expect(AccessoryKind(name: "MX Master 3") == .other && AccessoryKind(name: "MX Master 3", controller: true) == .controller)
    #expect(AccessoryKind(name: "Xbox Wireless Controller") == .controller && AccessoryKind(name: "Gaming Mouse") == .mouse)
    #expect(AccessoryKind.trackpad.symbol == "rectangle.and.hand.point.up.left.fill")   // no trackpad symbol exists
  }
  @Test func connectRingAndDisconnect() {
    let c = AccessoryBattery.wing(name: "Magic Mouse", kind: .magicMouse, percent: 82, connected: true)
    #expect(c.ringFrom == 0 && c.level == 0.82 && c.value == "82 %" && c.tint == .green && c.kind == .accessories)
    let d = AccessoryBattery.wing(name: "Magic Mouse", kind: .magicMouse, percent: 82, connected: false)
    #expect(d.ringFrom == 0.82 && d.level == 0 && d.value == "Disconnected")
    #expect(AccessoryBattery.wing(name: "Pad", kind: .controller, percent: nil, connected: true).ringFrom == nil)   // no battery: no ring
    #expect(AccessoryBattery.tint(15) == .orange && AccessoryBattery.tint(10) == .red)
  }
  @Test func lowWarnsOncePerCharge() {
    var w = AccessoryBattery.Warnings(), r = false
    r = w.check("m", percent: 14); #expect(!r)
    r = w.check("m", percent: 10); #expect(r)
    r = w.check("m", percent: 8); #expect(!r)     // already warned
    r = w.check("m", percent: 13); #expect(!r)    // not charged enough to re-arm
    r = w.check("m", percent: 9); #expect(!r)
    r = w.check("m", percent: 60); #expect(!r)    // charged: re-armed
    r = w.check("m", percent: 7); #expect(r)
    r = w.check("k", percent: 5); #expect(r)      // per device
  }
  @Test func accessoriesPopupDefaults() {
    #expect(WingKind.accessories.defaultOn(islandMac: false) && WingKind.accessories.defaultOn(islandMac: true))
    #expect(!PopupKind.accessories.fullScreenDefault)
  }
}

@Suite struct CaptureTests {
  @Test func popupOnlyWhenSomethingStarts() {
    let zoom = CaptureState(mic: true, app: "zoom.us")
    let w = CaptureState.wing(from: .idle, to: zoom)
    #expect(w?.symbol == "mic.fill" && w?.label == "zoom.us" && w?.value == "Microphone" && w?.tint == .orange && w?.kind == .capture)
    #expect(CaptureState.wing(from: zoom, to: .idle) == nil)                                          // stopping: no pop-up
    #expect(CaptureState.wing(from: zoom, to: CaptureState(mic: true, app: "FaceTime")) == nil)      // same mic, other app
    let cam = CaptureState.wing(from: zoom, to: CaptureState(mic: true, camera: true, app: "zoom.us"))
    #expect(cam?.symbol == "video.fill" && cam?.tint == .green && cam?.value == "Camera and mic")
    #expect(!PopupKind.capture.fullScreenDefault)
  }
  @Test func pillText() {
    #expect(CaptureState(mic: true).short == "Mic" && CaptureState(camera: true).short == "Camera")
    #expect(CaptureState(mic: true, app: "Microsoft Teams").short == "Microsoft …")
    #expect(!CaptureState.idle.active && CaptureState(camera: true).active)
  }
  @Test func captureRanksAfterAgentsBeforeMusic() {
    #expect(LivePair.arrange([.capture, .music], previous: .none) == LivePair(main: .capture, bubble: .music))
  }
}

@Suite struct StopwatchAndExtrasTests {
  @Test func stopwatchCountsPausesAndResets() {
    let t0 = Date(timeIntervalSince1970: 1000)
    var w = Stopwatch()
    #expect(!w.isActive && w.elapsed(now: t0) == 0)
    w.start(now: t0)
    #expect(w.isRunning && abs(w.elapsed(now: t0.addingTimeInterval(42.7)) - 42.7) < 1e-6)
    w.pause(now: t0.addingTimeInterval(50))
    #expect(!w.isRunning && w.isActive && w.elapsed(now: t0.addingTimeInterval(500)) == 50)   // paused: frozen
    w.toggle(now: t0.addingTimeInterval(100))
    #expect(w.elapsed(now: t0.addingTimeInterval(110)) == 60)                                // resumes from 50
    w.reset()
    #expect(w.state == .idle)
    #expect(Stopwatch.format(42.7) == "0:42" && Stopwatch.format(3729) == "1:02:09")   // whole seconds, rounded down
  }
  @Test func newKindsArrange() {
    // A stopwatch with music: music keeps the pill, the stopwatch buds off; the hotspot never pushes music out.
    #expect(LivePair.arrange([.stopwatch, .music], previous: LivePair(main: .music)) == LivePair(main: .music, bubble: .stopwatch))
    #expect(LivePair.arrange([.music, .hotspot], previous: .none) == LivePair(main: .music, bubble: .hotspot))
    #expect(LivePair.arrange([.hotspot, .calendar], previous: .none) == LivePair(main: .hotspot))
  }
  @Test func unlockPopup() {
    #expect(unlockWing.symbol == "lock.open.fill" && unlockWing.kind == .unlock && !PopupKind.unlock.fullScreenDefault)
    #expect(WingKind.unlock.defaultOn(islandMac: false) && WingKind.unlock.defaultOn(islandMac: true))
  }
}

@Suite struct SongRecognitionTests {
  @Test func messages() {
    #expect(SongRecognition.message(domain: "com.apple.ShazamKit", code: 202) == SongRecognition.notSetUp)
    #expect(SongRecognition.message(domain: "com.apple.ShazamKit", code: 201).contains("201"))
    #expect(SongRecognition.noMatch.contains("headphones"))
    // In-app wording names the framework, never Apple's product name on its own.
    for m in [SongRecognition.micOff, SongRecognition.noMatch, SongRecognition.notSetUp] { #expect(!m.contains("Shazam ") && !m.contains("Dynamic Island")) }
  }
}
