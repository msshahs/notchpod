import AppKit
import NotchpodCore
import SwiftUI

/// Per-screen state. `displayed` is the state the shape is showing (or morphing to).
@MainActor @Observable final class IslandModel {
  let layout: IslandLayout
  var displayed: IslandState = .closed
  /// What the content may treat as "on screen" (clocks, bars): set at once when growing, but only after the morph
  /// has settled when shrinking, so no SwiftUI re-render lands mid-spring (measured: a 20 ms gap otherwise).
  @ObservationIgnored var settled: IslandState = .closed { didSet { settle() } }
  /// What views observe (assigned only on a real change: every assignment re-evaluates the big open view).
  private(set) var contentOpen = false
  private(set) var compactLive = false
  private func settle() {
    let o = settled == .open, c = settled == .compact || settled == .compactPeek
    if contentOpen != o { contentOpen = o }
    if compactLive != c { compactLive = c }
  }
  var wing: Wing?
  var lastWing: Wing?                    // what the wing content shows; kept while it fades out
  var compact: AppModel.Compact?         // the live activity shown at rest, if any
  var lastCompact: AppModel.Compact?
  var wingSide: CGFloat?                 // each side of the pop-up on screen, sized to its text
  var compactSide = IslandLayout.compactWing   // each side of the live activity, sized to its text
  var bubble: AppModel.Compact?          // a second live activity in the round bubble right of the pill
  var lastBubble: AppModel.Compact?
  /// The side the shape uses for a state (pop-ups and live activities size themselves; nil = the state's default).
  func side(for s: IslandState) -> CGFloat? {
    switch s { case .wing: wingSide; case .compact, .compactPeek: compactSide; default: nil }
  }
  init(layout: IslandLayout) { self.layout = layout }
}

// MARK: Panel

/// Borderless, non-activating, transparent: never steals focus.
final class NotchPanel: NSPanel {
  var allowKey = false
  override var canBecomeKey: Bool { allowKey }   // only while open, so buttons and search work without activating us
  override var canBecomeMain: Bool { false }
  /// Keys no view took (no text field has the keyboard): true = handled (the calculator card).
  var onKey: (NSEvent) -> Bool = { _ in false }
  override func keyDown(with e: NSEvent) { if !onKey(e) { super.keyDown(with: e) } }
  /// A click on the open island makes it key first, so that same click reaches the view: a text view doesn't take the
  /// first mouse, so the click into a note only made the panel key and the cursor (and the first typing) went nowhere.
  override func sendEvent(_ e: NSEvent) {
    if e.type == .leftMouseDown, allowKey, !isKeyWindow { makeKey() }
    super.sendEvent(e)
  }

  init(frame: CGRect, fullScreenSpaces: Bool) {
    super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    isFloatingPanel = true
    level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
    // Quiet full screen on (default): join full-screen Spaces, the app keeps the island quiet there (nothing at rest, hover opens).
    // Off: no .fullScreenAuxiliary, so the system keeps us out of full-screen Spaces at zero cost.
    collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    if fullScreenSpaces { collectionBehavior.insert(.fullScreenAuxiliary) }
    backgroundColor = .clear; isOpaque = false; hasShadow = false; isMovable = false
    isReleasedWhenClosed = false; hidesOnDeactivate = false
    appearance = NSAppearance(named: .darkAqua)
  }
}

// MARK: The morph (Core Animation)

/// The panel's content view, sized once to the largest state. Nothing here resizes a window or builds views
/// while animating: the black shape is a CAShapeLayer whose path springs in the render server, and the content
/// was built at launch and only fades/slides. Transparent pixels pass clicks through to the menu bar (WindowServer
/// hit-tests by alpha). It also owns the hover tracking area, takes file drops, and receives scroll (swipe) events
/// for our window only.
final class IslandRootView: NSView {
  let shape = ShapeView()
  private let glass = NSVisualEffectView()   // Glass look: blur behind, masked by the same morphing outline
  private let glassMask = CAShapeLayer()
  private let tint = CAGradientLayer()       // Glass look: black at the notch row (it must read as the notch), light below
  private let tintMask = CAShapeLayer()
  private let content = NSView()             // clipped to the shape by `clip`, so content never spills mid-morph
  private let clip = CAShapeLayer()
  private let strip = NSView()               // invisible hover strip on screens without a notch
  private let hosts: [IslandState: NSView]
  /// One plain layer-backed box per host: the content's fade, blur and scale run on the box, the live activity's
  /// hover swell on the host inside it, so the two never fight over one transform.
  private var boxes: [IslandState: NSView] = [:]
  private let blur: CIFilter = { let f = CIFilter(name: "CIGaussianBlur")!; f.name = "blur"; f.setValue(0, forKey: kCIInputRadiusKey); return f }()
  private var generation = 0
  // The second live activity: a black circle and the neck that pinches off between it and the pill, drawn over the
  // shell, plus its own small content host (outside `content`, which is clipped to the pill).
  private let bubble = CAShapeLayer(), neck = CAShapeLayer()
  private let bubbleBox = NSView()
  /// A picture of a host's old content, fading out while the host already shows the new one (a swap). No SwiftUI
  /// change lands mid-spring this way.
  private let ghost = NSView()
  private var bubbleShown: CGRect?
  let layout: IslandLayout
  var interactive = false                    // the content takes clicks only while open
  var hotSize = CGSize.zero { didSet { if hotSize != oldValue { updateTrackingAreas() } } }
  var onHover: (Bool) -> Void = { _ in }
  var onScroll: (NSEvent) -> Void = { _ in }
  var onTap: () -> Void = {}
  var onMenu: (NSEvent) -> Void = { _ in }
  var onDrag: (DragEvent) -> Bool = { _ in false }
  var onSettled: (IslandState) -> Void = { _ in }
  enum DragEvent { case entered, moved(AppModel.DropTarget), exited, dropped([URL], AppModel.DropTarget) }
  private var area: NSTrackingArea?
  private(set) var inside = false

  /// `live`: this island shows live activities at rest (Settings › Displays › Show); only then does it need the bubble.
  init(model: IslandModel, app: AppModel, actions: Actions, live: Bool = true) {
    let l = model.layout
    layout = l
    let o = l.shapeRect(.open)
    hosts = [
      .open: ContentHost(rootView: OpenView(model: model, app: app, actions: actions).frame(width: o.width, height: o.height, alignment: .top)
        .environment(\.liveIsland, true)),
      .wing: ContentHost(rootView: WingContent(model: model)),
      .compact: ContentHost(rootView: CompactContent(model: model, app: app)),
    ]
    super.init(frame: CGRect(origin: .zero, size: l.panelFrame.size))
    wantsLayer = true
    glass.frame = bounds; glass.material = .hudWindow; glass.blendingMode = .behindWindow; glass.state = .active
    glass.appearance = NSAppearance(named: .darkAqua); glass.wantsLayer = true
    glassMask.frame = bounds; glassMask.path = l.path(.closed); glass.layer?.mask = glassMask
    // y-up: start at the bottom. Solid black down to just below the notch row, then the wallpaper glows through.
    let h = bounds.height, row = (h - l.core.height - 6) / h
    tint.frame = bounds; tint.startPoint = CGPoint(x: 0.5, y: 0); tint.endPoint = CGPoint(x: 0.5, y: 1)
    tint.colors = [NSColor.black.withAlphaComponent(0.30).cgColor, NSColor.black.withAlphaComponent(0.42).cgColor, NSColor.black.cgColor]
    tint.locations = [0, NSNumber(value: Double(max(0, row - 0.12))), NSNumber(value: Double(max(0, row)))]
    tintMask.frame = bounds; tintMask.path = l.path(.closed); tint.mask = tintMask
    shape.frame = bounds; shape.wantsLayer = true
    shape.layer?.shadowColor = NSColor.black.cgColor
    shape.layer?.shadowRadius = 14; shape.layer?.shadowOffset = CGSize(width: 0, height: -6); shape.layer?.shadowOpacity = 0
    shape.shapeLayer.path = l.path(.closed)
    content.frame = bounds; content.wantsLayer = true
    clip.frame = bounds; clip.path = l.path(.closed)
    content.layer?.mask = clip
    for (s, h) in hosts {
      // Pop-ups and live activities size themselves: their hosts take the widest shape; content centres in it.
      let r = l.shapeRect(s), wide = l.shapeRect(.wing)
      let box = NSView(frame: s == .open ? r : CGRect(x: wide.minX, y: r.minY, width: wide.width, height: r.height))
      box.wantsLayer = true; box.layerUsesCoreImageFilters = true
      h.frame = box.bounds; box.addSubview(h)
      box.alphaValue = 0; box.isHidden = true; content.addSubview(box); boxes[s] = box
    }
    ghost.wantsLayer = true; ghost.layerUsesCoreImageFilters = true; ghost.alphaValue = 0; ghost.isHidden = true
    content.addSubview(ghost)
    strip.wantsLayer = true
    // Alpha just above 0 so WindowServer hit-tests it (fully clear pixels pass through).
    strip.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.005).cgColor
    strip.isHidden = l.drawsCore
    for b in [bubble, neck] { b.fillColor = NSColor.black.cgColor; b.isHidden = true; shape.layer?.addSublayer(b) }
    bubbleBox.wantsLayer = true; bubbleBox.layerUsesCoreImageFilters = true
    bubbleBox.frame = l.bubbleRect(side: IslandLayout.compactWing)
    if live {
      let bubbleHost = ContentHost(rootView: BubbleContent(model: model, app: app))
      bubbleHost.frame = bubbleBox.bounds; bubbleBox.addSubview(bubbleHost)
    }
    bubbleBox.alphaValue = 0; bubbleBox.isHidden = true
    addSubview(strip); addSubview(glass); addSubview(shape); addSubview(content); addSubview(bubbleBox)
    shape.layer?.addSublayer(tint)
    setLook(Prefs.shared.look)
    registerForDraggedTypes([.fileURL])
    setAccessibilityRole(.group); setAccessibilityLabel("Notchpod")
  }
  required init?(coder: NSCoder) { fatalError() }

  /// Black: solid like the camera housing. Glass: the whole shell is glass — the wallpaper, blurred, glows through
  /// a tint that stays black at the notch row and lightens below it, enough for white text on any wallpaper.
  /// Reduce Transparency: black.
  func setLook(_ look: Look) {
    let glassy = look == .glass && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    glass.isHidden = !glassy
    tint.isHidden = !glassy
    shape.shapeLayer.fillColor = glassy ? NSColor.clear.cgColor : NSColor.black.cgColor
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }   // first click works on a non-key panel
  override func hitTest(_ p: NSPoint) -> NSView? {
    guard interactive else { return frame.contains(p) ? self : nil }   // closed/peek/wing: the whole island is one tap target
    return super.hitTest(p)
  }
  override func mouseDown(with e: NSEvent) { if !interactive { onTap() } }
  override func rightMouseDown(with e: NSEvent) { onMenu(e) }

  var hotRect: CGRect { CGRect(x: (bounds.width - hotSize.width) / 2, y: bounds.height - hotSize.height, width: hotSize.width, height: hotSize.height) }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let area { removeTrackingArea(area) }
    // Carry our inside/outside belief over to the new rect; AppKit sends the next enter/exit on a real
    // mouse move. (Reading mouseLocationOutsideOfEventStream here instead gave stale positions on this
    // non-key panel and made the island open/close by itself.)
    let a = NSTrackingArea(rect: hotRect, options: NSTrackingArea.Options([.mouseEnteredAndExited, .activeAlways]).union(inside ? .assumeInside : []), owner: self)
    addTrackingArea(a); area = a
    strip.frame = hotRect
  }
  override func mouseEntered(with e: NSEvent) { e.trackingArea === area ? setInside(true) : super.mouseEntered(with: e) }
  override func mouseExited(with e: NSEvent) { e.trackingArea === area ? setInside(false) : super.mouseExited(with: e) }
  override func scrollWheel(with e: NSEvent) { onScroll(e); super.scrollWheel(with: e) }
  private func setInside(_ v: Bool) {
    guard v != inside else { return }
    inside = v; onHover(v)
  }
  /// After a drop the pointer is inside but no tracking event says so: start from "outside" again.
  func forgetInside() { inside = false; updateTrackingAreas() }

  // MARK: File drops (drop on the notch to keep; the right part of the open island is AirDrop)

  private func target(_ info: NSDraggingInfo) -> AppModel.DropTarget {
    let p = convert(info.draggingLocation, from: nil), o = layout.shapeRect(.open)
    return p.x > o.maxX - o.width * 0.3 ? .airdrop : .shelf
  }
  override func draggingEntered(_ info: NSDraggingInfo) -> NSDragOperation { _ = onDrag(.entered); return .copy }
  override func draggingUpdated(_ info: NSDraggingInfo) -> NSDragOperation { _ = onDrag(.moved(target(info))); return .copy }
  override func draggingExited(_ info: NSDraggingInfo?) { _ = onDrag(.exited) }
  override func performDragOperation(_ info: NSDraggingInfo) -> Bool {
    let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    return !urls.isEmpty && onDrag(.dropped(urls, target(info)))
  }

  /// Starts the morph to `target` in this run-loop turn (on screen next frame). Interrupts any running morph
  /// from where it is on screen. `steps`: the outline of each step and when it starts (a swap squashes first, the
  /// open island collapses in two steps); the last one is the target. `swap`: the live activity / pop-up host keeps
  /// showing but its content changes, so it fades out and back in.
  func apply(_ target: IslandState, steps: [(path: CGPath, step: Motion.Step)], motion: Motion.Resolved, rich: Bool,
             delay: Double, out: Double, swap: IslandState? = nil) {
    guard let to = steps.last?.path else { return }
    let now = CACurrentMediaTime()
    generation += 1
    let gen = generation
    CATransaction.begin(); CATransaction.setDisableActions(true)
    // Hide faded-out content only once the morph has settled: a main-thread commit mid-spring can cost a frame.
    CATransaction.setCompletionBlock { [weak self] in
      guard let self else { return }
      for v in self.boxes.values + [self.bubbleBox, self.ghost] where v.alphaValue == 0 { v.isHidden = true }
      if gen == self.generation {
        for v in self.boxes.values + [self.bubbleBox, self.ghost] { v.layer?.filters = nil }   // no blur pass at rest
        self.ghost.layer?.contents = nil
        if self.bubbleShown == nil { self.bubble.isHidden = true }
        self.neck.isHidden = true
      }
      self.onSettled(target)
    }
    for layer in [shape.shapeLayer, clip, glassMask, tintMask] {
      var from = layer.presentation()?.path ?? layer.path
      for k in Self.morphKeys { layer.removeAnimation(forKey: k) }
      layer.path = to
      for (i, s) in steps.enumerated() {
        guard let a = Self.pathAnimation(motion, s.step.token, from: from, to: s.path) else { continue }
        if s.step.start > 0 { a.beginTime = now + s.step.start; if i == 0 { a.fillMode = .backwards } }
        layer.add(a, forKey: Self.morphKeys[i])
        from = s.path
      }
    }
    // Static shadow, only at rest while open: nothing blurs per frame during the morph.
    let s = shape.layer!
    s.removeAnimation(forKey: "shadow")
    s.shadowOpacity = target == .open ? 0.45 : 0
    s.shadowPath = target == .open ? to : nil
    if target == .open, case .spring(let t) = motion {
      let f = CABasicAnimation(keyPath: "shadowOpacity")
      f.fromValue = 0; f.beginTime = now + t.duration; f.duration = 0.15; f.fillMode = .backwards
      s.add(f, forKey: "shadow")
    }
    strip.isHidden = layout.drawsCore || target != .closed
    for (state, box) in boxes {
      let on = target == state || (state == .compact && target == .compactPeek)
      setVisible(box, on, swap: on && swap == state, delay: delay, out: out, motion: motion, rich: rich, now: now)
    }
    if swap != nil { setVisible(ghost, false, swap: false, delay: 0, out: out, motion: motion, rich: rich, now: now) }
    swell(hosts[.compact], target == .compactPeek, motion: motion)
    CATransaction.commit()
  }
  static let morphKeys = ["morph", "morph1", "morph2"]

  /// Shows, moves or hides the bubble (`rect` nil = merge back into the pill). Split: it starts tucked behind the
  /// notch's right end at `start` (when the pill's last step begins), springs out and a neck pinches off between it and
  /// the pill; merge: it springs back behind the pill. Reduce Motion: it fades in place. Call inside `apply`'s commit
  /// or on its own; it opens its own transaction.
  func setBubble(_ rect: CGRect?, tuck: CGRect, start: Double, pill: (from: CGFloat, to: CGFloat), intoPill: Bool, delay: Double,
                 rich: Bool, motion: Motion.Resolved) {
    let was = bubbleShown, now = CACurrentMediaTime()
    guard rect != was else { return }
    bubbleShown = rect
    CATransaction.begin(); CATransaction.setDisableActions(true)
    let fromPath = bubble.presentation()?.path ?? bubble.path
    let toRect = rect ?? tuck
    let to = CGPath(ellipseIn: toRect, transform: nil)
    bubble.removeAllAnimations(); neck.removeAllAnimations()
    bubble.path = to
    bubble.isHidden = false
    if case .none = motion { bubble.isHidden = rect == nil } else if rich && (rect != nil || intoPill) {
      let begin = was == nil ? CGPath(ellipseIn: tuck.insetBy(dx: tuck.width * 0.15, dy: tuck.height * 0.15), transform: nil) : fromPath
      let a = CASpringAnimation(perceptualDuration: Motion.bubble.duration, bounce: rect == nil ? 0 : Motion.bubble.bounce)
      a.keyPath = "path"; a.fromValue = begin; a.toValue = to; a.duration = a.settlingDuration
      if was == nil { a.beginTime = now + start; a.fillMode = .backwards }
      a.preferredFrameRateRange = Self.rate
      bubble.add(a, forKey: "move")
      if was == nil, let rect {   // the pinch: a band from the pill's end to the bubble's centre that narrows to nothing
        let samples = 6, pinch = Motion.neckPinch, mid = bounds.midX
        neck.isHidden = false
        neck.path = layout.neckPath(from: mid, to: mid, n: 0)
        let k = CAKeyframeAnimation(keyPath: "path")
        k.values = (0...samples).map { i -> CGPath in
          let t = Double(i) / Double(samples), time = 0.03 + t * pinch
          let cx = tuck.midX + (rect.midX - tuck.midX) * CGFloat(springProgress(time, Motion.bubble))
          let edge = mid + (pill.from + (pill.to - pill.from) * CGFloat(springProgress(time, Motion.grow))) / 2 - 12
          return layout.neckPath(from: edge, to: cx, n: CGFloat(1 - t * t))
        }
        k.beginTime = now + start; k.duration = 0.03 + pinch; k.fillMode = .backwards
        k.preferredFrameRateRange = Self.rate
        neck.add(k, forKey: "pinch")
      }
    } else {
      let f = CABasicAnimation(keyPath: "opacity"); f.fromValue = was == nil ? 0 : 1; f.toValue = rect == nil ? 0 : 1
      f.duration = Motion.fade; f.fillMode = .both; f.isRemovedOnCompletion = rect != nil
      bubble.opacity = rect == nil ? 0 : 1
      bubble.add(f, forKey: "fade")
    }
    if rect != nil { bubble.opacity = 1 }
    // The bubble's content: blurs in once the bubble has mostly arrived, out at once on a merge; moves with it.
    if let rect {
      let old = bubbleBox.layer?.presentation()?.position
      bubbleBox.frame = rect
      if let old, was != nil, rich, let l = bubbleBox.layer {
        let a = CASpringAnimation(perceptualDuration: Motion.bubble.duration, bounce: Motion.bubble.bounce)
        a.keyPath = "position"; a.fromValue = NSValue(point: old); a.toValue = NSValue(point: l.position); a.duration = a.settlingDuration
        a.preferredFrameRateRange = Self.rate
        l.add(a, forKey: "move")
      }
    }
    setVisible(bubbleBox, rect != nil, swap: false, delay: max(delay, start + 0.2), out: Motion.contentOut, motion: motion, rich: rich, now: now)
    CATransaction.commit()
  }

  /// The live activity's content grows a little with the hover swell (Atoll), springing with the shell.
  private func swell(_ v: NSView?, _ on: Bool, motion: Motion.Resolved) {
    guard let layer = v?.layer, let v else { return }
    let k = on ? IslandLayout.swellContentScale : 1
    let cx = v.bounds.midX, top = v.bounds.maxY   // grow from the top centre (y-up)
    var t = CATransform3DMakeTranslation(cx, top, 0); t = CATransform3DScale(t, k, k, 1); t = CATransform3DTranslate(t, -cx, -top, 0)
    let from = layer.presentation()?.transform ?? layer.transform
    guard !CATransform3DEqualToTransform(from, t) else { return }
    layer.removeAnimation(forKey: "swell")
    layer.transform = t
    guard case .spring(let s) = motion else { return }
    let a = CASpringAnimation(perceptualDuration: s.duration, bounce: s.bounce)
    a.keyPath = "transform"; a.fromValue = from; a.toValue = t; a.duration = a.settlingDuration
    a.preferredFrameRateRange = Self.rate
    layer.add(a, forKey: "swell")
  }

  /// Freezes what a pop-up / live-activity host shows, just before its content changes (see `ghost`).
  func freeze(_ s: IslandState) {
    guard let box = boxes[s], box.alphaValue > 0, !box.isHidden, let rep = box.bitmapImageRepForCachingDisplay(in: box.bounds) else { return }
    box.cacheDisplay(in: box.bounds, to: rep)
    let img = NSImage(size: box.bounds.size); img.addRepresentation(rep)
    CATransaction.begin(); CATransaction.setDisableActions(true)
    ghost.frame = box.frame; ghost.layer?.contents = img; ghost.layer?.contentsGravity = .resize
    ghost.alphaValue = 1; ghost.isHidden = false
    CATransaction.commit()
  }

  /// Content sharpens in place: fade + blur 6 → 0 + scale 0.96 → 1 from 40 % of the shell; out: fade + blur 0 → 4.
  /// A swap (same host, new content): the host starts hidden and comes in; its old picture (`ghost`) goes out.
  /// Reduce Motion: fades only.
  private func setVisible(_ v: NSView, _ on: Bool, swap: Bool, delay: Double, out: Double, motion: Motion.Resolved, rich: Bool, now: Double) {
    guard on != (v.alphaValue > 0) || swap, let layer = v.layer else { return }
    let from = swap ? 0 : layer.presentation()?.opacity ?? Float(v.alphaValue)
    layer.removeAnimation(forKey: "vis")
    v.alphaValue = on ? 1 : 0
    if on { v.isHidden = false }
    guard motion != .none else { v.isHidden = !on; return }
    let small = Self.centred(CATransform3DMakeScale(Motion.contentScale, Motion.contentScale, 1), in: layer)
    let g = CAAnimationGroup()
    func anim(_ key: String, _ a: Any, _ b: Any) -> CABasicAnimation { let x = CABasicAnimation(keyPath: key); x.fromValue = a; x.toValue = b; return x }
    if on {
      g.animations = [anim("opacity", from, 1)]
      if rich { g.animations! += [anim("filters.blur.inputRadius", Motion.blurIn, 0), anim("transform", NSValue(caTransform3D: small), NSValue(caTransform3D: CATransform3DIdentity))] }
      g.duration = Motion.contentIn
      g.timingFunction = CAMediaTimingFunction(name: .easeOut)
      g.beginTime = now + delay; g.fillMode = .backwards
    } else {
      g.animations = [anim("opacity", from, 0)]
      if rich { g.animations! += [anim("filters.blur.inputRadius", 0, Motion.blurOut)] }
      g.duration = out
      g.timingFunction = CAMediaTimingFunction(name: .easeIn)
    }
    if rich { layer.filters = [blur] }   // only while animating; the settle block takes it off again
    g.preferredFrameRateRange = Self.rate
    layer.add(g, forKey: "vis")
  }

  /// `t` around the layer's centre (AppKit view layers anchor at their bottom-left corner).
  static func centred(_ t: CATransform3D, in l: CALayer) -> CATransform3D {
    let x = l.bounds.width * (0.5 - l.anchorPoint.x), y = l.bounds.height * (0.5 - l.anchorPoint.y)
    return CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-x, -y, 0), t), CATransform3DMakeTranslation(x, y, 0))
  }

  static let rate = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)   // ProMotion: full rate

  static func pathAnimation(_ m: Motion.Resolved, _ token: SpringToken, from: CGPath?, to: CGPath) -> CAAnimation? {
    let a: CABasicAnimation
    switch m {
    case .none: return nil
    case .spring:
      let sp = CASpringAnimation(perceptualDuration: token.duration, bounce: token.bounce)
      sp.duration = sp.settlingDuration; a = sp
    case .fade(let d):
      a = CABasicAnimation(); a.duration = d; a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    }
    a.keyPath = "path"; a.fromValue = from; a.toValue = to
    a.preferredFrameRateRange = rate
    return a
  }

  /// On-screen shape bounds right now (for the frame meter).
  var presentedBounds: CGRect? { shape.shapeLayer.presentation()?.path?.boundingBox }

  /// Where a card sits in this view (y-up), from the open layout (calendar month scrolling).
  func cardRect(_ kind: WidgetKind) -> CGRect? {
    let p = Prefs.shared, l = WidgetLayout(p.layout.widgets), o = layout.shapeRect(.open)
    guard let i = l.widgets.firstIndex(of: kind) else { return nil }
    let f = p.size.cardFrames(for: l, notchHeight: layout.core.height, islandWidth: o.width)[i]
    return CGRect(x: o.minX + f.minX, y: o.maxY - f.maxY, width: f.width, height: f.height)
  }
}

/// A view whose backing layer is the island's CAShapeLayer. Never hit-tested itself.
final class ShapeView: NSView {
  override func makeBackingLayer() -> CALayer { CAShapeLayer() }
  var shapeLayer: CAShapeLayer { layer as! CAShapeLayer }
  override func hitTest(_ p: NSPoint) -> NSView? { nil }
}

/// Hosting view for the pre-built content: first click works on a non-key panel, size is ours.
final class ContentHost<V: View>: NSHostingView<V> {
  required init(rootView: V) { super.init(rootView: rootView); sizingOptions = [] }
  required init?(coder: NSCoder) { fatalError() }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: Controller

/// One island on one screen: panel + model + hover machine. All delays are single stored Tasks.
@MainActor final class IslandController {
  let model: IslandModel
  let panel: NotchPanel
  let root: IslandRootView
  var hover: HoverMachine
  var onSwipeSideways: (Swipe) -> Void = { _ in }
  var onGesture: (Swipe) -> Void = { _ in }
  var onOpen: () -> Void = {}
  /// The pointer reached the island: a themed island starts reading the pointer for its decorations' hover reactions.
  var onNear: () -> Void = {}
  var onDrop: ([URL], AppModel.DropTarget) -> Void = { _, _ in }
  var onMenu: (NSEvent, NSView) -> Void = { _, _ in }
  private let app: AppModel
  private let actions: Actions
  private var delay: Task<Void, Never>?
  private var wingTask: Task<Void, Never>?
  private var swipe = SwipeRecognizer()
  private var month = MonthScroller()
  #if DEBUG
  private let meter = FrameMeter()
  #endif
  private(set) var hidden = false
  private var shownSide: CGFloat?
  /// Settings › Themes: the decorations' click-through window, only while a theme is on (Classic: nil, costs nothing).
  private(set) var decor: Decor?

  /// Settings › Displays: Show, or Only on hover (no live activity at rest; hover opens it, pop-ups still show briefly).
  let mode: DisplayMode

  init(layout: IslandLayout, mode: DisplayMode = .show, app: AppModel, actions: Actions) {
    self.app = app; self.actions = actions; self.mode = mode
    model = IslandModel(layout: layout)
    hover = HoverMachine(openOnHover: Prefs.shared.openOn == .hover)
    panel = NotchPanel(frame: layout.panelFrame, fullScreenSpaces: Prefs.shared.quietFullScreen)   // fixed for the panel's life: never resized while animating
    root = IslandRootView(model: model, app: app, actions: actions, live: mode == .show)
    panel.contentView = root
    root.onHover = { [weak self] inside in self?.send(inside ? .enter : .exit) }
    root.onScroll = { [weak self] e in self?.scroll(e) }
    root.onTap = { [weak self] in self?.send(.click) }
    panel.onKey = { [weak self] e in
      guard let self, self.model.displayed == .open, self.hasCalculator else { return false }
      return Self.calculatorKey(e, app: app, actions: actions, panel: self.panel)
    }
    root.onMenu = { [weak self] e in guard let self else { return }; self.onMenu(e, self.root) }
    root.onDrag = { [weak self] e in self?.drag(e) ?? false }
    root.onSettled = { [weak self] t in   // an interrupted morph's completion (another target) changes nothing
      guard let self, t == self.model.displayed else { return }
      self.decor?.settled(t, shape: self.model.layout.shape(t, side: self.model.side(for: t)))
      guard self.model.settled != t else { return }
      self.model.settled = t
    }
    root.hotSize = hotSize(for: .closed)
    panel.orderFrontRegardless()
    setTheme(Prefs.shared.theme)
    // Another app comes forward (a click on it, ⌘Tab): the keyboard goes with it at once.
    activateObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
      let other = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier != getpid()
      MainActor.assumeIsolated { if other { self?.giveUpKeys() } }
    }
  }
  private var activateObserver: NSObjectProtocol?

  func tearDown() {
    decor?.close(); decor = nil
    delay?.cancel(); wingTask?.cancel(); panel.orderOut(nil); panel.close()
    if let o = activateObserver { NSWorkspace.shared.notificationCenter.removeObserver(o) }
  }

  var status: SelfHeal.PanelStatus { .init(displayID: model.layout.screen.id, frame: panel.frame, isVisible: panel.isVisible) }

  /// Per-app exceptions: hide the whole island while a chosen app is in front.
  func setHidden(_ h: Bool) {
    guard h != hidden else { return }
    hidden = h
    if h { forceClose(); panel.orderOut(nil) } else { panel.orderFrontRegardless() }
    decor?.setAllowed(!hidden && !quiet)
  }

  /// Puts on (or takes off) a theme's decorations, drawn for the shape the island shows now.
  func setTheme(_ t: ThemeChoice) {
    guard t.decorated else { decor?.close(); decor = nil; return }
    guard decor?.theme != t else { return }
    decor?.close()
    let d = Decor(theme: t, layout: model.layout, parent: panel)
    decor = d
    d.setAllowed(!hidden && !quiet)
    let s = model.displayed, shape = model.layout.shape(s, side: model.side(for: s))
    d.morph(to: s, shape: shape, steps: [], motion: .none)
    d.settled(s, shape: shape)
  }

  /// Something fills this screen. The app then gives us no live activity and only the pop-ups Settings › Full Screen
  /// allows; here the closed
  /// pill of a notch-less screen fades to near-invisible (still hit-testable, so hover opens it). With a notch the
  /// closed island is the notch itself: nothing to hide.
  private(set) var quiet = false
  func setQuiet(_ q: Bool) {
    guard q != quiet else { return }
    quiet = q
    if q, let w = model.wing, !Prefs.shared.showsInFullScreen(w.kind) { wingTask?.cancel(); model.wing = nil; render() }
    setLive(wantedLive)   // hides the live activity while quiet, brings it back after
    restAlpha()
    decor?.setAllowed(!hidden && !quiet)
  }
  private func restAlpha() {
    let a: CGFloat = quiet && !model.layout.hasNotch && model.displayed == .closed ? 0.02 : 1
    guard root.alphaValue != a else { return }
    NSAnimationContext.runAnimationGroup { $0.duration = a < 1 ? 0.25 : 0; root.animator().alphaValue = a }
  }

  private var hasCalculator: Bool { WidgetLayout(Prefs.shared.layout.widgets).widgets.contains(.calculator) }

  /// Typing into the calculator card (while open, with one in the layout): never over a text field, so a note being
  /// typed keeps its keys. Also used by the offscreen key audit.
  static func calculatorKey(_ e: NSEvent, app: AppModel, actions: Actions, panel: NSWindow) -> Bool {
    guard !(panel.firstResponder is NSTextView), e.modifierFlags.isDisjoint(with: [.control, .option]),
          let t = app.calc.typed(e.characters ?? "", command: e.modifierFlags.contains(.command)) else { return false }
    switch t {
    case .key(let k): app.calc.press(k)
    case .copy: if let s = app.calc.copyText { actions.copyText(s) }
    }
    return true
  }

  /// The island holds the keyboard only while the pointer is on it and it is open: leaving, closing or another app
  /// coming forward gives it back to the front app at once. A note keeps its text, not the cursor.
  func giveUpKeys() {
    guard panel.isKeyWindow else { return }
    panel.makeFirstResponder(nil)
    panel.resignKey()
  }

  // Hover / click / swipe -> HoverMachine -> one optional delay.
  func send(_ e: HoverMachine.Event) {
    if e == .enter, decor != nil { onNear() }
    if e == .exit { giveUpKeys() }
    if e == .enter && quiet && !Prefs.shared.fullScreenHover { return }   // Settings › Full Screen: click still opens
    let before = hover.state
    let d = hover.handle(e)
    delay?.cancel(); delay = nil
    if let d {
      delay = Task { [weak self] in
        try? await Task.sleep(for: .seconds(d.seconds))
        guard !Task.isCancelled else { return }
        self?.send(.delayFired(d.token))
      }
    }
    if hover.state != before {
      log.info("hover \(String(describing: e), privacy: .public) -> \(String(describing: self.hover.state), privacy: .public)")
      if hover.state == .peek, Prefs.shared.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
      if hover.state == .open { onOpen() }
      render()
    }
  }

  #if DEBUG
  /// Frame timing for a content-only transition (song cross-fade, month slide): `-measureFrames YES` only.
  func measure(_ label: String, seconds: Double) {
    meter.begin(label, on: root, for: seconds, target: .zero) { nil }
  }
  #endif

  func forceClose() { hover.reset(); delay?.cancel(); wingTask?.cancel(); model.wing = nil; render() }
  func open() { send(.click) }

  func show(_ w: Wing) {
    guard !quiet || Prefs.shared.showsInFullScreen(w.kind) else { return }   // Settings › Full Screen decides per kind
    if w.kind.themeEvent { decor?.event() }
    model.wing = w
    model.wingSide = model.layout.config.wingStyle == .below ? nil : WingView.side(for: w)
    wingTask?.cancel()
    wingTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(w.seconds))
      guard !Task.isCancelled, let self else { return }
      self.model.wing = nil; self.render()
    }
    render()
  }

  /// Replaces `original` if it is still the pop-up on screen: same timer, the shape reshapes without the swap morph.
  func update(_ original: Wing, to new: Wing) {
    guard let w = Wing.inPlace(shown: model.wing, original: original, with: new) else { return }
    model.wing = w
    model.wingSide = model.layout.config.wingStyle == .below ? nil : WingView.side(for: w)
    if model.displayed == .wing { shownKey = contentKey(.wing) }
    render()
  }

  private var wantedLive = LivePair.none
  /// One live activity (test hooks, previews).
  func setCompact(_ c: AppModel.Compact?) { setLive(LivePair(main: c)) }
  /// The pill's activity and the bubble's. Hover-only displays and quiet full screen show neither.
  func setLive(_ pair: LivePair) {
    wantedLive = pair
    let p = mode.liveActivity(quiet: quiet) ? pair : .none, c = p.main
    let side = CompactContent.side(for: c ?? model.lastCompact, app: app)
    guard c != model.compact || p.bubble != model.bubble || (c != nil && side != model.compactSide) else { return }
    model.compact = c
    model.bubble = c == nil ? nil : p.bubble
    if c != nil { model.compactSide = side }
    render()
  }

  private func drag(_ e: IslandRootView.DragEvent) -> Bool {
    switch e {
    case .entered: app.dragActive = true; app.dropTarget = .shelf; if hover.state != .open { send(.click) }
    case .moved(let t): if app.dropTarget != t { app.dropTarget = t }
    case .exited: app.dragActive = false; app.dropTarget = nil; send(.exit)
    case .dropped(let urls, let t):
      app.dragActive = false; app.dropTarget = nil
      onDrop(urls, t)
      root.forgetInside(); send(.exit)
      return true
    }
    return true
  }

  private func scroll(_ e: NSEvent) {
    // Over the open calendar's month, scrolling turns the month (Alcove) instead of being a swipe.
    if hover.state == .open, let r = root.cardRect(.calendar), r.contains(root.convert(e.locationInWindow, from: nil)),
       app.calendarAccess == .allowed {
      let ph: MonthScroller.Phase = e.momentumPhase != [] ? .momentum : !e.hasPreciseScrollingDeltas ? .wheel
        : e.phase.contains(.began) ? .began : e.phase.contains(.ended) || e.phase.contains(.cancelled) ? .ended : .changed
      if let step = month.feed(deltaY: e.scrollingDeltaY * (e.isDirectionInvertedFromDevice ? 1 : -1), phase: ph) {
        app.monthStep = step
        withAnimation(.spring(duration: 0.32, bounce: 0.12)) { app.selectedDay = MonthGrid.shift(app.selectedDay, by: step) }
      }
      return
    }
    guard Prefs.shared.gestures else { return }
    let phase: SwipeRecognizer.Phase = e.momentumPhase != [] ? .momentum
      : e.phase.contains(.began) ? .began : e.phase.contains(.ended) || e.phase.contains(.cancelled) ? .ended
      : e.phase.contains(.changed) ? .changed : .none
    guard let s = swipe.feed(deltaX: e.scrollingDeltaX, deltaY: e.scrollingDeltaY, phase: phase,
                             inverted: e.isDirectionInvertedFromDevice, precise: e.hasPreciseScrollingDeltas) else { return }
    // While open, vertical scrolling may be a list (clipboard, calendar): only the closed island takes swipe-down.
    log.info("swipe \(String(describing: s), privacy: .public) precise=\(e.hasPreciseScrollingDeltas, privacy: .public)")
    onGesture(s)
    switch s {
    case .down: send(.swipeOpen)
    case .up: send(.swipeClose)
    case .left, .right: onSwipeSideways(s)
    }
  }

  private func hotSize(for s: IslandState) -> CGSize {
    if s == .closed { return model.layout.hotSize }
    let sh = model.layout.shape(s, side: model.side(for: s)); return CGSize(width: sh.width, height: sh.height)
  }

  /// What the pill shows for a state (a swap when it changes while the pill stays): nil for states without content.
  private func contentKey(_ s: IslandState) -> String? {
    switch s {
    case .wing: model.wing.map { "w \($0.kind) \($0.label)" }
    case .compact, .compactPeek: model.compact.map { "c \($0) \(model.bubble != nil)" }   // a split or merge is a swap too
    default: nil
    }
  }
  private var shownKey: String?
  private var shownBubble: AppModel.Compact?

  /// Synchronous: the morph starts in the same run-loop turn as the hover/click that caused it.
  func render() {
    let target = displayedState(hover: hover.state, wingActive: model.wing != nil, compactActive: model.compact != nil)
    panel.allowKey = target == .open
    if target != .open { giveUpKeys() }
    // Open with the pointer on it and a calculator card: the keyboard comes here (no activation, the front app stays
    // front) until the island closes. A click on the panel does the same. Never while closed.
    if target == .open, root.inside, hasCalculator, !panel.isKeyWindow { panel.makeFirstResponder(nil); panel.makeKey() }
    let from = model.displayed, side = model.side(for: target), key = contentKey(target)
    let pill: Set<IslandState> = [.compact, .compactPeek, .wing]
    let swap = pill.contains(from) && pill.contains(target) && key != nil && shownKey != nil && key != shownKey
    // The content a host shows. A swap inside one host waits until the old content has faded out.
    let sameHost = swap && (from == .wing) == (target == .wing)
    let lp = ProcessInfo.processInfo.isLowPowerModeEnabled, rm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let style = Prefs.shared.motion, rich = Motion.rich(style: style, reduceMotion: rm, lowPower: lp)
    let showContent = { [model] in
      if let w = model.wing { model.lastWing = w }
      if let c = model.compact { model.lastCompact = c }
      if let b = model.bubble { model.lastBubble = b }
    }
    if sameHost { root.freeze(target == .wing ? .wing : .compact) }
    showContent()
    // Same state, new size (a pop-up replaced by a wider one, a live activity with longer text) or new content: reshape.
    let oldSide = shownSide
    let bubble = target == .compact || target == .compactPeek ? model.bubble : nil
    guard target != from || side != oldSide || key != shownKey || bubble != shownBubble else { return }
    model.displayed = target; shownSide = side; shownKey = key; shownBubble = bubble
    restAlpha()
    if target.rank > from.rank { model.settled = target }
    let plan = Motion.plan(from: from, to: target, swap: swap)
    let steps = rich ? plan : [Motion.Step(.target, plan.last!.token)]
    let paths = steps.map { st -> (path: CGPath, step: Motion.Step) in
      switch st.outline {
      case .target: (model.layout.path(target, side: side), st)
      case .closed: (model.layout.path(.closed), st)
      case .squashed: (model.layout.path(model.layout.squashed(model.layout.shape(from, side: oldSide))), st)
      }
    }
    let motion = Motion.resolve(steps.last!.token, style: style, reduceMotion: rm, lowPower: lp)
    root.hotSize = hotSize(for: target)
    root.interactive = target == .open
    let delay = Motion.contentDelay(steps, motion)
    #if DEBUG
    let last = steps.last!
    meter.begin("\(from)→\(target)\(swap ? " swap" : "")", on: root, for: max(last.start + last.token.duration * 1.6, delay + Motion.contentIn),
                target: model.layout.path(target, side: side).boundingBox) { [weak root] in root?.presentedBounds }
    #endif
    root.apply(target, steps: paths, motion: motion, rich: rich, delay: delay, out: swap ? Motion.swapOut : Motion.contentOut,
               swap: sameHost ? (target == .wing ? .wing : .compact) : nil)
    // The pill's width when its last step starts (squashed, the notch after a collapse, or as it was) and at the end.
    let l = model.layout, w1 = l.shape(target, side: side).width
    let w0: CGFloat = switch steps.count > 1 ? steps[steps.count - 2].outline : .target {
    case .closed: l.shape(.closed).width
    case .squashed: l.squashed(l.shape(from, side: oldSide)).width
    case .target: from == .compact || from == .compactPeek ? l.shape(from, side: oldSide).width : l.core.width
    }
    root.setBubble(bubble.map { _ in l.bubbleRect(side: side ?? IslandLayout.compactWing, swollen: target == .compactPeek) },
                   tuck: l.bubbleTuck(pillWidth: bubble == nil ? w1 : w0), start: steps.last!.start, pill: (w0, w1),
                   intoPill: target == .compact || target == .compactPeek, delay: delay, rich: rich, motion: motion)
    // The theme rides the same springs, step by step (last, so the island's own morph is committed first).
    if let decor {
      let shapes = steps.map { st -> (shape: ShapeSize, start: Double, token: SpringToken) in
        switch st.outline {
        case .target: (l.shape(target, side: side), st.start, st.token)
        case .closed: (l.shape(.closed), st.start, st.token)
        case .squashed: (l.squashed(l.shape(from, side: oldSide)), st.start, st.token)
        }
      }
      decor.morph(to: target, shape: l.shape(target, side: side), steps: shapes, motion: motion)
    }
  }
}
