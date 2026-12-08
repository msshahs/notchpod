import AppKit
import NotchpodCore
import QuartzCore

// Battery rules for themes. At rest the decorations are a few still pictures; nothing in the app runs per frame.
// Everything that moves is Core Animation, played by the render server:
// - the island's morph: each group of pieces rides on the island's own spring (open, close, pop-ups), so the theme is
//   always on;
// - bursts (hover, open, an event, the look's coarse interval): finite animations that end by themselves;
// - Live motion (festive looks, Settings › Themes): a few slow repeating animations (twinkle, drifting flakes, an
//   occasional sway or glint) at 15 fps, removed while the display sleeps, the screen is locked, something is full
//   screen, Low Power or Reduce Motion is on.
// The pointer is read from a global mouse-moved monitor (no Accessibility, no clicks taken) that exists only while the
// pointer is near the island: it is armed when the pointer reaches the island and removes itself once it leaves.

/// A transparent window that never takes a click: decorations over the menu bar and the desktop are click-through.
final class PassThroughPanel: NSPanel {
  let host = CALayer()
  init(frame: CGRect, level: NSWindow.Level) {
    super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    self.level = level
    ignoresMouseEvents = true; backgroundColor = .clear; isOpaque = false; hasShadow = false; isMovable = false
    collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
    isReleasedWhenClosed = false; hidesOnDeactivate = false
    let v = NSView(frame: CGRect(origin: .zero, size: frame.size))
    v.layer = host; v.wantsLayer = true   // layer-hosting: nothing draws but our layers
    contentView = v
  }
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

enum ThemeBurst { case hover, open, event, interval(IntervalBurst.Kind) }

/// One island's decorations: a click-through child window over the island panel.
@MainActor final class Decor {
  let theme: ThemeChoice
  private let layout: IslandLayout
  private let art: Art
  private let window: PassThroughPanel
  private let root = CALayer(), back = CALayer(), front = CALayer(), ambientLayer = CALayer()
  private let backCut = CAShapeLayer()
  private let ox: CGFloat, H: CGFloat, W: CGFloat, scale: CGFloat
  private let menuBar: CGFloat
  /// Per group, its back and front layer. Left and right sit in wrappers clipped at the centre line (cheap bounds clip).
  private var groups: [DecorGroup: (back: CALayer, front: CALayer)] = [:]
  private var scene: Scene?
  private var built: ShapeSize?        // the shape the pictures are painted for
  private var shown: ShapeSize?        // the shape the island shows (or is heading to)
  private var shownState = IslandState.closed
  private var statusLeft: CGFloat?
  private struct Item { let layer: CALayer; let piece: Piece; let group: DecorGroup }
  private var items: [Item] = []
  private var sweeps: [(item: Item, model: SnowSweep)] = []
  private var glows: [CALayer] = []
  private var tinted: [CAGradientLayer] = []
  private var lenses: [(wrap: CALayer, spot: CALayer, ring: CALayer, color: CALayer)] = []
  private var rims: [CAShapeLayer] = []
  private var rimGradient: CAGradientLayer?
  private var hotspot: CALayer?
  private var train: (layer: CALayer, wheels: [CALayer], spec: TrainSpec, steam: CAEmitterLayer)?
  private var run = TrainRun()
  private var pendingEvent = false
  private var lastEvent = -1e9
  private var allowed = true
  private var ambientOn = false
  private var palette: [CGColor] = Decor.defaultPalette
  private var cleanup: Task<Void, Never>?
  private var flight: PassThroughPanel?
  private var arrive: Task<Void, Never>?
  private var runEnd: Task<Void, Never>?

  init(theme: ThemeChoice, layout: IslandLayout, parent: NSWindow) {
    self.theme = theme; self.layout = layout
    let p = layout.panelFrame
    let f = CGRect(x: p.minX - 130, y: p.minY - 110, width: p.width + 260, height: p.height + 110)
    window = PassThroughPanel(frame: f, level: parent.level)
    scale = parent.screen?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    art = Decor.art(scale)
    ox = layout.core.midX - f.minX; H = f.height; W = f.width
    menuBar = max(layout.screen.menuBarHeight, layout.core.height)
    root.frame = CGRect(origin: .zero, size: f.size)
    for l in [back, ambientLayer, front] { l.frame = root.bounds; root.addSublayer(l) }
    backCut.frame = root.bounds; backCut.fillRule = .evenOdd; back.mask = backCut
    window.host.addSublayer(root)
    parent.addChildWindow(window, ordered: .above)
  }

  func close() {
    cleanup?.cancel(); arrive?.cancel(); runEnd?.cancel(); flight?.close(); flight = nil
    window.parent?.removeChildWindow(window); window.orderOut(nil); window.close()
  }

  /// One sprite cache per screen scale, shared by every island; dropped when no island wears a theme.
  private static var arts: [CGFloat: Art] = [:]
  static func art(_ scale: CGFloat) -> Art { arts[scale] ?? { let a = Art(scale: scale); arts[scale] = a; return a }() }
  static func dropArt() { arts = [:] }
  /// Lets the sprites go (they are baked into the pictures); the next repaint paints the ones it needs again.
  static func purgeSprites() { arts.values.forEach { $0.purge() }; malloc_zone_pressure_relief(nil, 0) }

  static let defaultPalette = [rgba(120, 170, 255, 1), rgba(176, 120, 255, 1), rgba(90, 220, 230, 1)]

  // MARK: Showing

  /// Hidden while the island is hidden (per-app exceptions) or quiet (full screen).
  func setAllowed(_ on: Bool) {
    guard on != allowed else { return }
    allowed = on
    if on { window.orderFront(nil); root.isHidden = false; if let s = shown { morph(to: shownState, shape: s, steps: [], motion: .none) } }
    else { root.isHidden = true; window.orderOut(nil); stopAmbient() }
    applyAmbient()
  }

  /// The island starts a morph to `shape`: every group rides the island's own spring (`steps`: the shell's steps, as
  /// shapes with their start times). Growing past what the pictures cover repaints them for the target first.
  func morph(to state: IslandState, shape s: ShapeSize, steps: [(shape: ShapeSize, start: Double, token: SpringToken)], motion: Motion.Resolved) {
    arrive?.cancel()
    let from = shown
    shown = s; shownState = state
    guard allowed else { return }
    let now = CACurrentMediaTime()
    if DecorRepaint.before(state, s, built: built) {
      CATransaction.flush()   // the island's own morph reaches the render server first; painting never delays it
      if state != .peek, state != .compactPeek, theme == .christmas(.complete) { statusLeft = measureStatusLeft() }   // one read per rest
      rebuild(s)
      if let from, case .spring = motion { place(at: from) }   // start where the old shape was, then ride the spring
    }
    CATransaction.begin(); CATransaction.setDisableActions(true)
    // Only on hover: the island draws nothing at rest, so its decorations fade out as it shrinks away.
    let vis: Float = s.width > 0 ? 1 : 0
    if root.opacity != vis {
      let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = root.presentation()?.opacity ?? root.opacity; a.duration = 0.18
      root.opacity = vis; root.add(a, forKey: "fade")
    }
    for (g, pair) in groups {
      for l in [pair.back, pair.front] {
        var fromPos = l.presentation()?.position ?? l.position
        l.removeAnimation(forKey: "morph"); l.removeAnimation(forKey: "morph1")
        l.position = position(g, s)
        if case .spring = motion {
          for (i, st) in steps.enumerated() {
            let to = position(g, st.shape)
            let a = CASpringAnimation(perceptualDuration: st.token.duration, bounce: st.token.bounce)
            a.keyPath = "position"; a.fromValue = NSValue(point: fromPos); a.toValue = NSValue(point: to); a.duration = a.settlingDuration
            a.beginTime = now + st.start; if i == 0 { a.fillMode = .backwards }
            a.preferredFrameRateRange = IslandRootView.rate
            l.add(a, forKey: i == 0 ? "morph" : "morph1"); fromPos = to
          }
        }
      }
      if g == .hat { fadeGroup(pair, HatSpot.visible(s) ? 1 : 0) }
    }
    // the island's outline: the back pieces' cut-out and the everyday rims morph with the same springs
    let outlines: [(CAShapeLayer, (ShapeSize) -> CGPath)] = [(backCut, cutPath)] + rims.map { ($0, rimOutline) }
    for (layer, make) in outlines {
      var fromPath = layer.presentation()?.path ?? layer.path
      layer.removeAnimation(forKey: "morph"); layer.removeAnimation(forKey: "morph1")
      layer.path = make(s)
      if case .spring = motion {
        for (i, st) in steps.enumerated() {
          let to = make(st.shape)
          let a = CASpringAnimation(perceptualDuration: st.token.duration, bounce: st.token.bounce)
          a.keyPath = "path"; a.fromValue = fromPath; a.toValue = to; a.duration = a.settlingDuration
          a.beginTime = now + st.start; if i == 0 { a.fillMode = .backwards }
          a.preferredFrameRateRange = IslandRootView.rate
          layer.add(a, forKey: i == 0 ? "morph" : "morph1"); fromPath = to
        }
      }
    }
    if theme == .christmas(.complete) { cloudFor(s) }
    CATransaction.commit()
    applyAmbient()
    if state == .open, from.map({ $0.height < s.height }) ?? false { burst(.open) }
  }

  /// The island came to rest in `state`. Resting shapes the pictures weren't painted for are repainted a beat later.
  func settled(_ state: IslandState, shape s: ShapeSize) {
    shown = s; shownState = state
    guard s.width > 0 else { return }
    if pendingEvent, state == .closed || state == .compact { pendingEvent = false; burst(.event) }
    // A live activity whose text changes (an agent's status, a song title) changes width by a few points each time:
    // the pictures already cover that (each half reaches past the centre), so only a real change of shape repaints.
    guard state != .peek, state != .compactPeek, scene == nil || !DecorRepaint.close(s, built) else { return }
    arrive?.cancel()
    arrive = Task { [weak self] in
      try? await Task.sleep(for: .seconds(0.3))
      guard !Task.isCancelled, let self, self.shown == s, self.allowed else { return }
      if self.theme == .christmas(.complete) { self.statusLeft = self.measureStatusLeft() }
      self.rebuild(s)
    }
  }

  /// A timer finished or a device connected: play once the island is back at rest.
  func event() {
    let now = CACurrentMediaTime()
    guard now - lastEvent > 30 else { return }   // never back to back
    lastEvent = now; pendingEvent = true
    ripple()
  }

  private func fadeGroup(_ pair: (back: CALayer, front: CALayer), _ to: Float) {
    for l in [pair.back, pair.front] where l.opacity != to {
      let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = l.presentation()?.opacity ?? l.opacity; a.duration = 0.18
      l.opacity = to; l.add(a, forKey: "fade")
    }
  }

  // MARK: Geometry

  private func frame(_ r: CGRect) -> CGRect { CGRect(x: r.minX + ox, y: H - r.maxY, width: r.width, height: r.height) }
  private func point(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + ox, y: H - p.y) }
  private var bounds: CGRect { CGRect(x: -ox, y: 0, width: W, height: H) }
  private var centre: CGPoint { CGPoint(x: W / 2, y: H / 2) }

  /// A group layer's position for shape `s`: moved by how far its spot moved from where the pictures were painted.
  private func position(_ g: DecorGroup, _ s: ShapeSize) -> CGPoint {
    guard let b = built else { return centre }
    let d = CGVector(dx: anchor(g, s).x - anchor(g, b).x, dy: anchor(g, s).y - anchor(g, b).y)
    return CGPoint(x: centre.x + d.dx, y: centre.y - d.dy)
  }
  private func anchor(_ g: DecorGroup, _ s: ShapeSize) -> CGPoint { g.anchor(s, menuBar: menuBar, statusLeft: statusLeft, notch: layout.hasNotch) }
  private func place(at s: ShapeSize) {
    CATransaction.begin(); CATransaction.setDisableActions(true)
    for (g, pair) in groups { pair.back.position = position(g, s); pair.front.position = position(g, s) }
    backCut.path = cutPath(s)
    CATransaction.commit()
  }
  private func islandOutline(_ s: ShapeSize) -> CGPath {
    islandPath(in: CGRect(x: ox - s.width / 2, y: H - s.height, width: s.width, height: s.height), top: s.topRadius, bottom: s.bottomRadius)
  }
  /// The island's sides and bottom without the top edge (that one runs along the screen's top): the everyday rims.
  /// Grown by half a line so the stroke lies just outside the island (none of it over a pop-up's wings or the notch).
  private func rimOutline(_ s: ShapeSize) -> CGPath {
    let g = ShapeSize(width: s.width + 1.2, height: s.height + 0.6, topRadius: s.topRadius, bottomRadius: s.bottomRadius + 0.6)
    return Self.rim(CGRect(x: ox - g.width / 2, y: H - g.height, width: g.width, height: g.height), g)
  }
  static func rim(_ r: CGRect, _ s: ShapeSize) -> CGPath {
    let p = CGMutablePath(), full = islandPath(in: r, top: s.topRadius, bottom: s.bottomRadius)
    full.applyWithBlock { e in   // the same elements, minus the closing edge
      let pts = e.pointee.points
      switch e.pointee.type {
      case .moveToPoint: p.move(to: pts[0])
      case .addLineToPoint: p.addLine(to: pts[0])
      case .addQuadCurveToPoint: p.addQuadCurve(to: pts[1], control: pts[0])
      case .addCurveToPoint: p.addCurve(to: pts[2], control1: pts[0], control2: pts[1])
      case .closeSubpath: break
      @unknown default: break
      }
    }
    return p
  }
  /// Everything but the island: back pieces never draw over it.
  private func cutPath(_ s: ShapeSize) -> CGPath {
    let p = CGMutablePath(); p.addRect(root.bounds); p.addPath(islandOutline(s)); return p
  }
  /// Where a piece is now (island-local), with its group's offset for the shown shape.
  private func now(_ i: Item, _ r: CGRect) -> CGRect {
    guard let b = built, let s = shown else { return r }
    let a = anchor(i.group, s), a0 = anchor(i.group, b)
    return r.offsetBy(dx: a.x - a0.x, dy: a.y - a0.y)
  }

  // MARK: Building (once per resting shape, or before growing)

  private func groupOf(_ p: Piece) -> DecorGroup? {
    if let g = p.group { return g }
    let r = p.rect
    if r.maxX <= 1 { return .left }
    if r.minX >= -1 { return .right }
    if r.width > 120 { return nil }   // spans the centre: split into halves
    return .centre
  }

  private func makeGroups() {
    back.sublayers = nil; front.sublayers = nil; groups = [:]
    for container in [back, front] {
      func layer() -> CALayer { let l = CALayer(); l.bounds = root.bounds; l.position = centre; return l }
      let wl = CALayer(), wr = CALayer()
      wl.frame = CGRect(x: 0, y: 0, width: ox, height: H); wl.masksToBounds = true
      wr.frame = CGRect(x: ox, y: 0, width: W - ox, height: H); wr.masksToBounds = true; wr.bounds.origin = CGPoint(x: ox, y: 0)
      let l = layer(), r = layer(), c = layer(), h = layer(), k = layer()
      wl.addSublayer(l); wr.addSublayer(r)
      let below = scene?.centreBelow ?? false
      for x in (below ? [c, wl, wr] : [wl, wr, c]) + [h, k] { container.addSublayer(x) }
      let isBack = container === back
      for (g, x) in [(DecorGroup.left, l), (.right, r), (.centre, c), (.hat, h), (.park, k)] {
        let pair = groups[g] ?? (back: x, front: x)
        groups[g] = isBack ? (back: x, front: pair.front) : (back: pair.back, front: x)
      }
    }
  }

  private func rebuild(_ s: ShapeSize) {
    #if DEBUG
    let t0 = CACurrentMediaTime()
    defer { log.info("theme build \(Int(s.width), privacy: .public)x\(Int(s.height), privacy: .public) \(Int((CACurrentMediaTime() - t0) * 1000), privacy: .public) ms") }
    #endif
    CATransaction.begin(); CATransaction.setDisableActions(true)
    if theme == .christmas(.complete), statusLeft == nil { statusLeft = measureStatusLeft() }
    let sc = Scenes.build(theme, shape: s, menuBar: menuBar, art: art, statusLeft: statusLeft, notch: layout.hasNotch)
    stopAmbient()
    scene = sc; built = s
    items = []; sweeps = []; glows = []; tinted = []; lenses = []; train = nil
    makeGroups()
    // Still pieces are baked into one picture per group and side (behind / in front), flushed before a moving layer
    // lands in the same container so the stacking order stays the design's.
    var batches: [String: [Piece]] = [:]
    func key(_ g: DecorGroup, _ back: Bool) -> String { "\(g)\(back)" }
    func flush(_ g: DecorGroup, _ back: Bool) {
      guard let batch = batches.removeValue(forKey: key(g, back)), let first = batch.first else { return }
      let r = batch.dropFirst().reduce(first.rect) { $0.union($1.rect) }.intersection(bounds).integral
      if !r.isEmpty { container(g, back).addSublayer(picture(r, batch)) }
    }
    let m = DecorGroup.overlap
    for p in sc.pieces {
      var targets: [(DecorGroup, Piece)] = []
      if let g = groupOf(p) { targets = [(g, p)] }
      else if case .paint = p.kind {   // spans the centre: two halves, each with an overlap the wrapper clips away
        for (half, clip) in [(DecorGroup.left, CGRect(x: -1e4, y: -1e4, width: 1e4 + m, height: 2e4)), (.right, CGRect(x: -m, y: -1e4, width: 1e4 + m, height: 2e4))] {
          var q = p; q.rect = p.rect.intersection(clip).intersection(bounds).integral; q.group = half
          if !q.rect.isEmpty { targets.append((half, q)) }
        }
      } else { targets = [(.centre, p)] }
      for (g, q) in targets {
        if case .paint = q.kind, !q.layered, !q.lowRes { batches[key(g, q.back), default: []].append(q); continue }
        flush(g, q.back)
        switch q.kind {
        case .glow(let c, let a): container(g, q.back).addSublayer(glowLayer(q.rect, c, a))
        case .paint: add(q, g)
        case .train(let t): container(g, q.back).addSublayer(trainLayer(q.rect, t))
        }
      }
    }
    for g in DecorGroup.allCases { flush(g, true); flush(g, false) }
    reach = min(70, (sc.pieces.map(\.rect.maxY).max() ?? s.height) - s.height + 6)   // how far below the island pieces hang
    scene?.pieces = []   // painted: the drawing closures (and the sprites they hold) can go
    rimLayers(sc.rim, s)
    for (g, pair) in groups { pair.back.position = centre; pair.front.position = centre; if g == .hat { pair.front.opacity = HatSpot.visible(s) ? 1 : 0; pair.back.opacity = pair.front.opacity } }
    backCut.path = cutPath(s)
    if theme == .christmas(.complete) { cloudFor(s) }
    if flight != nil { hideParked(fade: false) }   // repainted mid-flight: the new parked pictures stay away until it lands
    CATransaction.commit()
    applyAmbient()
    relief?.cancel()
    relief = Task { try? await Task.sleep(for: .seconds(1.5)); if !Task.isCancelled { malloc_zone_pressure_relief(nil, 0) } }   // painting leaves freed scratch pages dirty; hand them back once things are still
  }
  private var relief: Task<Void, Never>?

  private func container(_ g: DecorGroup, _ isBack: Bool) -> CALayer { isBack ? groups[g]!.back : groups[g]!.front }

  private func add(_ p: Piece, _ g: DecorGroup) {
    let l: CALayer
    if let sp = p.shared { l = CALayer(); l.frame = frame(p.rect); l.contents = sp.image; l.contentsScale = art.s }
    else { l = picture(p.rect.intersection(bounds).integral, [p], lowRes: p.lowRes) }
    let f = l.frame
    l.anchorPoint = CGPoint(x: (point(p.pivot).x - f.minX) / f.width, y: (point(p.pivot).y - f.minY) / f.height)
    l.frame = f
    switch p.motion { case .sparkle, .light: l.opacity = 0; default: break }
    var top: CALayer = l
    if p.lens {   // seen only through the pointer's lens and the waves
      let color = CALayer(); color.frame = f; color.backgroundColor = palette[0]
      l.frame = color.bounds; color.mask = l
      let wrap = CALayer(); wrap.frame = root.bounds; wrap.addSublayer(color)
      let m = CALayer(); m.frame = root.bounds
      let spot = CAGradientLayer(); spot.type = .radial; spot.startPoint = CGPoint(x: 0.5, y: 0.5); spot.endPoint = CGPoint(x: 1, y: 1)
      spot.colors = [CGColor(gray: 1, alpha: 1), CGColor(gray: 1, alpha: 0)]; spot.bounds = CGRect(x: 0, y: 0, width: 64, height: 64); spot.opacity = 0
      let ring = CAGradientLayer(); ring.type = .radial; ring.startPoint = CGPoint(x: 0.5, y: 0.5); ring.endPoint = CGPoint(x: 1, y: 1)
      ring.colors = [0, 0, 1, 0].map { CGColor(gray: 1, alpha: $0) }; ring.locations = [0, 0.78, 0.9, 1]; ring.opacity = 0
      ring.bounds = CGRect(x: 0, y: 0, width: 40, height: 40); ring.position = point(CGPoint(x: 0, y: built?.height ?? 32))
      m.addSublayer(spot); m.addSublayer(ring); wrap.mask = m
      lenses.append((wrap, spot, ring, color)); top = wrap
    } else if let t = p.tint {
      let gl = CAGradientLayer(); gl.frame = f; gl.startPoint = CGPoint(x: 0, y: 0.5); gl.endPoint = CGPoint(x: 1, y: 0.5)
      let span = (built?.width ?? 200) / 2 + 50
      gl.startPoint.x = (ox - span - f.minX) / f.width; gl.endPoint.x = (ox + span - f.minX) / f.width
      gl.colors = t == .palette ? palette : [palette[0], palette[0]]
      l.frame = gl.bounds; l.anchorPoint = CGPoint(x: 0.5, y: 0.5); l.position = CGPoint(x: gl.bounds.midX, y: gl.bounds.midY)
      gl.mask = l; gl.opacity = 0.85
      tinted.append(gl); top = gl
    }
    container(g, p.back).addSublayer(top)
    var kept = p; kept.kind = .paint({ _ in }); kept.shared = nil   // painted already: keep no sprite alive through the drawing
    let item = Item(layer: l, piece: kept, group: g)
    items.append(item)
    if p.motion == .sweep { sweeps.append((item, SnowSweep(heal: 1.6))) }
  }

  private func picture(_ r: CGRect, _ pieces: [Piece], lowRes: Bool = false) -> CALayer {
    let sc = lowRes ? min(1, scale) : scale
    let big = r.width * r.height * sc * sc * 4 > 48_000   // an IOSurface takes whole 16 KB pages: small pieces stay images
    let pen = Pen(r.width, r.height, scale: sc, origin: r.origin, surface: big)
    // Nothing is painted inside the island: over a hardware notch those pixels don't exist, so a snow cap overlapping
    // the edge would hide the bottom of a pop-up's wings but not of the notch between them (the centre looked deeper).
    if let b = built {
      let outside = P(); outside.p.addRect(r.insetBy(dx: -1, dy: -1))
      outside.p.addPath(islandPath(in: CGRect(x: -b.width / 2, y: 0, width: b.width, height: b.height), top: b.topRadius, bottom: b.bottomRadius),
                        transform: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: b.height))
      pen.clip(outside, evenOdd: true)
    }
    for p in pieces {
      guard case .paint(let draw) = p.kind else { continue }
      pen.save(); pen.clip(P().rect(p.rect.minX, p.rect.minY, p.rect.width, p.rect.height)); draw(pen); pen.restore(); pen.blur = 0
    }
    let l = CALayer()
    l.frame = frame(r); l.contents = big ? pen.finished as Any : pen.image; l.contentsScale = sc
    return l
  }

  private func glowLayer(_ r: CGRect, _ c: RGB, _ a: CGFloat) -> CALayer {
    // Clipped at the menu-bar line, so a soft glow never tints menu titles or status icons.
    let clip = CALayer(); clip.frame = frame(CGRect(x: -ox, y: menuBar, width: W, height: H - menuBar)); clip.masksToBounds = true
    let g = CAGradientLayer()
    g.type = .radial; g.startPoint = CGPoint(x: 0.5, y: 0.5); g.endPoint = CGPoint(x: 1, y: 1)
    g.colors = [1, 0.62, 0.26, 0.08, 0].map { rgba(c, $0) }
    g.locations = [0, 0.18, 0.42, 0.7, 1]
    let f = frame(r); g.frame = f.offsetBy(dx: -clip.frame.minX, dy: -clip.frame.minY); g.opacity = Float(a)
    clip.addSublayer(g); glows.append(g)
    return clip
  }

  // MARK: Everyday rims (morph with the island's path)

  private func rimLayers(_ rim: Scene.Rim?, _ s: ShapeSize) {
    rims = []; rimGradient = nil; hotspot = nil
    guard let rim else { return }
    let outline = rimOutline(s)
    func line(_ w: CGFloat) -> CAShapeLayer {
      let l = CAShapeLayer(); l.frame = root.bounds; l.path = outline; l.fillColor = nil; l.strokeColor = CGColor(gray: 1, alpha: 1); l.lineWidth = w
      rims.append(l); return l
    }
    switch rim {
    case .aurora:
      let g = CAGradientLayer(); g.frame = root.bounds; g.startPoint = CGPoint(x: (ox - s.width / 2 - 50) / W, y: 0.5); g.endPoint = CGPoint(x: (ox + s.width / 2 + 50) / W, y: 0.5)
      g.colors = palette; g.mask = line(0.9); g.opacity = 0.5
      front.addSublayer(g); rimGradient = g
      let spot = CAGradientLayer(); spot.type = .radial; spot.startPoint = CGPoint(x: 0.5, y: 0.5); spot.endPoint = CGPoint(x: 1, y: 1)
      spot.colors = [rgba(255, 255, 255, 0.55), rgba(255, 255, 255, 0)]; spot.bounds = CGRect(x: 0, y: 0, width: 150, height: 90); spot.opacity = 0
      spot.compositingFilter = "plusL"
      back.addSublayer(spot); hotspot = spot
    case .graphite:
      let hair = line(0.7); hair.strokeColor = CGColor(gray: 1, alpha: 0.17); front.addSublayer(hair)
      let box = CALayer(); box.frame = root.bounds; box.mask = line(1.2)
      let spot = CAGradientLayer(); spot.type = .radial; spot.startPoint = CGPoint(x: 0.5, y: 0.5); spot.endPoint = CGPoint(x: 1, y: 1)
      spot.colors = [CGColor(gray: 1, alpha: 0.6), CGColor(gray: 1, alpha: 0)]; spot.bounds = CGRect(x: 0, y: 0, width: 92, height: 92)
      spot.position = point(CGPoint(x: -DecorGeometry.halfWidth(s) * 0.42, y: s.height)); spot.opacity = 0.55
      box.addSublayer(spot); front.addSublayer(box); hotspot = spot
    case .dots: break
    }
  }

  /// Graphite: one thin ripple out from the island on an event.
  private func ripple() {
    guard scene?.rim == .graphite, let s = shown, motionAllowed else { return }
    let r = CAShapeLayer(); r.frame = root.bounds; r.fillColor = nil; r.strokeColor = CGColor(gray: 1, alpha: 0.5); r.lineWidth = 0.8
    let grown = ShapeSize(width: s.width + 48, height: s.height + 24, topRadius: s.topRadius, bottomRadius: s.bottomRadius + 19)
    r.path = rimOutline(grown); r.opacity = 0
    let p = CABasicAnimation(keyPath: "path"); p.fromValue = rimOutline(s); p.toValue = r.path; p.timingFunction = CAMediaTimingFunction(name: .easeOut)
    let o = CABasicAnimation(keyPath: "opacity"); o.fromValue = 1; o.toValue = 0
    let g = CAAnimationGroup(); g.animations = [p, o]; g.duration = 1.1; g.preferredFrameRateRange = Self.rate
    front.addSublayer(r); r.add(g, forKey: "ripple")
    Task { [weak r] in try? await Task.sleep(for: .seconds(1.2)); r?.removeFromSuperlayer() }
  }

  /// Aurora / Dot glyph: the album's colours (three from the artwork), swept in over 1.3 s.
  func setPalette(_ colors: [CGColor]?) {
    let new = colors ?? Self.defaultPalette
    guard new != palette else { return }
    palette = new
    for g in tinted + [rimGradient].compactMap({ $0 }) {
      let to = g.colors?.count == 2 && g !== rimGradient && (g.colors?.first as! CGColor) == (g.colors?.last as! CGColor) ? [new[0], new[0]] : new
      let a = CABasicAnimation(keyPath: "colors"); a.fromValue = g.presentation()?.colors ?? g.colors; a.toValue = to; a.duration = 1.3
      g.colors = to; g.add(a, forKey: "colors")
    }
    for l in lenses { l.color.backgroundColor = new[0] }
    if motionAllowed, scene?.rim == .aurora { flare() }
    if motionAllowed, scene?.rim == .dots { wave(0) }
  }

  private func flare() {
    for g in tinted + [rimGradient].compactMap({ $0 }) {
      let a = CAKeyframeAnimation(keyPath: "opacity"); a.values = [g.opacity, 1, g.opacity]; a.keyTimes = [0, 0.3, 1]; a.duration = 2.4
      a.preferredFrameRateRange = Self.rate; g.add(a, forKey: "flare")
    }
  }

  /// Dot glyph: one wave out from the centre through the bright dots.
  private func wave(_ delay: Double) {
    let now = CACurrentMediaTime()
    for l in lenses {
      let s = CABasicAnimation(keyPath: "bounds.size"); s.fromValue = NSValue(size: CGSize(width: 20, height: 12)); s.toValue = NSValue(size: CGSize(width: W, height: W * 0.6))
      let o = CAKeyframeAnimation(keyPath: "opacity"); o.values = [0, 1, 0]; o.keyTimes = [0, 0.15, 1]
      let g = CAAnimationGroup(); g.animations = [s, o]; g.duration = 2.2; g.beginTime = now + delay; g.preferredFrameRateRange = Self.rate
      l.ring.add(g, forKey: "wave\(delay)")
    }
  }

  // MARK: Bursts (finite Core Animation, then nothing)

  static let rate = CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)
  static let slow = CAFrameRateRange(minimum: 8, maximum: 12, preferred: 10)   // slow fades and drifts read fine at 10 fps

  /// May anything move by itself now? Reduce Motion, Low Power, Motion › Off, full screen or hidden: no.
  private var motionAllowed: Bool {
    allowed && (shown?.width ?? 0) > 0 && !ProcessInfo.processInfo.isLowPowerModeEnabled
      && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && Prefs.shared.motion != .off
  }

  func burst(_ k: ThemeBurst) {
    guard motionAllowed, let scene else { return }
    let now = CACurrentMediaTime()
    if scene.rim == .dots, case .event = k { wave(0); wave(0.45) }
    if scene.rim == .graphite || scene.rim == .aurora, case .event = k { flare() }
    switch k {
    case .open:   // lights flicker on, a puff of snow falls off the edge, ornaments get a nudge
      for i in items {
        switch i.piece.motion {
        case .light(let d):
          let a = CAKeyframeAnimation(keyPath: "opacity"); a.values = [0, 0.9, 0.2, 1, 0.5, 0]; a.duration = 1.4; a.beginTime = now + 0.15 + d * 0.15
          a.preferredFrameRateRange = Self.rate; i.layer.add(a, forKey: "burst")
        case .swing(let v): i.layer.add(Self.keyframes("transform.rotation.z", 4, Self.swing(v * 0.4)), forKey: "burst")
        default: break
        }
      }
      if !scene.snow.isEmpty { puff() }
      return
    case .interval(.sleigh): fly(); return
    case .interval(.ornaments): flyIn(); return
    case .interval(.lap): lap(); return
    case .hover, .event: break
    }
    let long = 8.0
    for i in items {
      let l = i.layer
      switch i.piece.motion {
      case .swing(let v): l.add(Self.keyframes("transform.rotation.z", 4, Self.swing(v)), forKey: "burst")
      case .wave: l.add(Self.keyframes("transform.rotation.z", 2.6) { t in sin(9 * t) * 0.45 * min(1, t / 0.3) * (1 - sstep(2, 2.6, t)) }, forKey: "burst")
      case .pop:
        let a = Self.keyframes("position", 2) { t in
          let b = sin(min(1, t / 0.25) * .pi / 2) * exp(-1.6 * t); return NSValue(point: CGPoint(x: 5 * b, y: 2 * b))
        }
        a.isAdditive = true; l.add(a, forKey: "burst")
      case .sparkle(let d), .light(let d):
        let a = CAKeyframeAnimation(keyPath: "opacity")
        a.values = [0, 1, 0.35, 1, 0.5, 1, 0]; a.duration = long - min(d, 2); a.beginTime = now + d
        a.preferredFrameRateRange = Self.rate
        l.add(a, forKey: "burst")
      default: break
      }
    }
    if !scene.snow.isEmpty { snow(scene.snow, seconds: long) }
    if scene.sleighPark != nil, scene.flight == .straight { fly() }
    lap()
  }

  /// Samples `f(t)` at 30 fps for `duration` s into a keyframe animation.
  static func keyframes(_ key: String, _ duration: Double, fps: Double = 30, _ f: (Double) -> Any) -> CAKeyframeAnimation {
    let a = CAKeyframeAnimation(keyPath: key)
    a.values = stride(from: 0.0, through: duration, by: 1 / fps).map { f($0) }
    a.duration = duration; a.calculationMode = .linear; a.preferredFrameRateRange = fps > 20 ? rate : slow
    return a
  }
  /// A damped pendulum kicked with angular speed `v` (the design's: stiffness 16, damping 1.3).
  static func swing(_ v: CGFloat) -> (Double) -> Any {
    let wd = (16 - 1.3 * 1.3 / 4).squareRoot()
    return { t in Double(v) / wd * exp(-0.65 * t) * sin(wd * t) }
  }

  private func emitter(_ sprites: [Sprite], at: CGPoint, width: CGFloat, rate: Float, velocity: CGFloat) -> CAEmitterLayer {
    let e = CAEmitterLayer()
    e.frame = root.bounds
    e.emitterShape = .line; e.emitterPosition = at; e.emitterSize = CGSize(width: width, height: 1)
    e.emitterCells = sprites.map { sp in
      let c = CAEmitterCell(), big = sp.size.width > 10
      c.contents = sp.image; c.birthRate = (big ? rate / 4 : rate) / Float(sprites.count)
      c.lifetime = 7; c.velocity = velocity * (big ? 1.4 : 1); c.velocityRange = 5; c.yAcceleration = -2
      c.emissionLongitude = -.pi / 2; c.emissionRange = 0.35
      c.scale = (big ? 0.7 : 0.55) / art.s; c.scaleRange = c.scale * 0.45
      c.spinRange = big ? 0.8 : 0; c.alphaRange = 0.3; c.alphaSpeed = -0.13
      return c
    }
    return e
  }

  private func snow(_ sprites: [Sprite], seconds: Double) {
    guard let s = shown else { return }
    let e = emitter(sprites, at: point(CGPoint(x: 0, y: menuBar + 2)), width: s.width + 180, rate: 9 * Float(1 + s.width / 400), velocity: 11)
    ambientLayer.addSublayer(e)
    cleanup?.cancel()
    cleanup = Task { [weak e] in
      try? await Task.sleep(for: .seconds(seconds)); e?.birthRate = 0
      try? await Task.sleep(for: .seconds(7.5)); e?.removeFromSuperlayer()
    }
  }

  /// Opening: a puff of snow falls off the island's lower edge.
  private func puff() {
    guard let s = shown else { return }
    let e = emitter(scene?.snow ?? [], at: point(CGPoint(x: 0, y: s.height + 2)), width: s.width - 40, rate: 60, velocity: 8)
    e.emitterCells?.forEach { $0.lifetime = 2.2; $0.alphaSpeed = -0.45; $0.yAcceleration = -30 }
    e.beginTime = CACurrentMediaTime() + 0.18
    ambientLayer.addSublayer(e)
    Task { [weak e] in
      try? await Task.sleep(for: .seconds(0.55)); e?.birthRate = 0
      try? await Task.sleep(for: .seconds(2.4)); e?.removeFromSuperlayer()
    }
  }

  // MARK: Live motion (festive looks): a short gentle pulse now and then, nothing in between

  /// The app decides (theme motion, display asleep, locked, full screen, Low Power, Reduce Motion); `allowed` adds hidden/quiet.
  private var wantsAmbient = false
  func setAmbient(_ on: Bool) { wantsAmbient = on; applyAmbient() }

  private func applyAmbient() {
    let on = wantsAmbient && allowed && theme.festive && scene != nil && motionAllowed
    if on { if !ambientOn { startAmbient() } } else { stopAmbient() }   // idempotent: app switches re-check often
  }

  /// Measured (2026-12-01): continuously repeating animations, even at 10 fps, kept the render server busy for the whole
  /// time (WindowServer +18 points). Now: one coarse wake every `pulseEvery` s plays a finite ~4 s pulse on a handful
  /// of small layers (three bulbs twinkle, a glint, now and then a sway and one drifting flake), then nothing at all.
  static let pulseEvery = 20.0
  private var pulseTask: Task<Void, Never>?
  private var pulseN = 0

  private func stopAmbient() {
    ambientOn = false
    pulseTask?.cancel(); pulseTask = nil
  }

  private func startAmbient() {
    guard !ambientOn else { return }
    ambientOn = true
    pulseTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(2))
      while !Task.isCancelled {
        self?.pulse()
        try? await Task.sleep(for: .seconds(Self.pulseEvery))   // energy-ok: one wake per 20 s, only while Live motion is on and visible
      }
    }
  }

  /// Skipped when nobody is looking: another display is active, or no input for two minutes (the screen dims soon).
  private var watched: Bool {
    let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    let active = NSScreen.main.map { $0.frame == layout.screen.frame } ?? true
    return idle < Self.idleLimit && active
  }
  /// Seconds without input after which Live pauses (hidden pref `liveIdleLimit`, for energy measurements on an idle Mac).
  static let idleLimit: Double = { let v = UserDefaults.standard.double(forKey: "liveIdleLimit"); return v > 0 ? v : 120 }()

  private func pulse() {
    guard ambientOn, motionAllowed, !lit, flight == nil, watched, let s = shown else { return }
    pulseN += 1
    let now = CACurrentMediaTime(), twinkle = CAFrameRateRange(minimum: 4, maximum: 8, preferred: 6)
    let lights = items.filter { if case .light = $0.piece.motion { true } else { false } }
    for k in 0..<min(3, lights.count) {
      let l = lights[(pulseN * 3 + k * 5) % lights.count].layer
      let a = CAKeyframeAnimation(keyPath: "opacity"); a.values = [0, 0.6, 0.15, 0.5, 0]; a.duration = 3.2
      a.beginTime = now + Double(k) * 0.45; a.preferredFrameRateRange = twinkle
      l.add(a, forKey: "amb")
    }
    let glints = items.filter { if case .sparkle = $0.piece.motion { true } else { false } }
    if !glints.isEmpty {
      let a = CAKeyframeAnimation(keyPath: "opacity"); a.values = [0, 0.9, 0]; a.duration = 0.7; a.beginTime = now + 1.2
      a.preferredFrameRateRange = Self.slow
      glints[pulseN % glints.count].layer.add(a, forKey: "amb")
    }
    let swings = items.filter { if case .swing = $0.piece.motion { true } else { false } }
    if pulseN % 2 == 0, !swings.isEmpty, case .swing(let v) = swings[(pulseN / 2) % swings.count].piece.motion {
      swings[(pulseN / 2) % swings.count].layer.add(Self.keyframes("transform.rotation.z", 3, fps: 10, Self.swing(v * 0.22)), forKey: "amb")
    }
    // one flake drifting down in front of the desktop, below the menu bar
    guard pulseN % 2 == 1, let flake = scene?.snow.first else { return }
    let h = Rand.hash(CGFloat(pulseN) * 4.1 + 1), x0 = (h - 0.5) * (s.width + 100), y0 = max(menuBar, s.height) + 4
    let l = CALayer(); l.contents = flake.image; l.contentsScale = art.s
    let sz = flake.size.width * 0.55; l.bounds = CGRect(x: 0, y: 0, width: sz, height: sz); l.opacity = 0
    let p = CABasicAnimation(keyPath: "position"); p.fromValue = NSValue(point: point(CGPoint(x: x0, y: y0)))
    p.toValue = NSValue(point: point(CGPoint(x: x0 + 6, y: y0 + 34)))
    let o = CAKeyframeAnimation(keyPath: "opacity"); o.values = [0, 0.8, 0.8, 0]; o.keyTimes = [0, 0.2, 0.7, 1]
    let g = CAAnimationGroup(); g.animations = [p, o]; g.duration = 4; g.preferredFrameRateRange = Self.slow
    p.preferredFrameRateRange = Self.slow; o.preferredFrameRateRange = Self.slow
    ambientLayer.addSublayer(l); l.add(g, forKey: "amb")
    Task { [weak l] in try? await Task.sleep(for: .seconds(4.1)); l?.removeFromSuperlayer() }
  }

  // MARK: The pointer (hover reactions; the island only opens from the island itself)

  private var last: (p: CGPoint, t: Double)?
  private var inside = false
  private var kicked: [ObjectIdentifier: Double] = [:]
  private var lastSweep = 0.0, sweptFrom: CGFloat?
  private var reach: CGFloat = 40
  private var overSleigh = false, overShelf = false, lit = false
  private var waveAt = -10.0

  /// A mouse move (screen coordinates). Returns false at once when the pointer is not near this island.
  @discardableResult func pointer(_ sp: CGPoint) -> Bool {
    let p = CGPoint(x: sp.x - layout.core.midX, y: layout.screen.frame.maxY - sp.y)
    // Near = where the pieces are: around the island's shape, the hat on its left, a parked sleigh on its right.
    guard allowed, let s = shown, scene != nil, p.x > -s.width / 2 - 60, p.x < s.width / 2 + 90, p.y > -2, p.y < s.height + reach else {
      if inside { leave() }
      return false
    }
    inside = true
    let t = CACurrentMediaTime()
    defer { last = (p, t) }
    var vx: CGFloat = 0, speed: CGFloat = 0
    if let last, t - last.t > 0.001, t - last.t < 0.2 {
      vx = (p.x - last.p.x) / CGFloat(t - last.t); speed = hypot(vx, (p.y - last.p.y) / CGFloat(t - last.t))
    }
    let near = abs(p.x) < s.width / 2 + 50 && p.y < s.height + 60
    hoverLights(near)
    // swing what the pointer brushes past
    for i in items {
      guard case .swing = i.piece.motion, abs(vx) > 20 else { continue }
      let r = now(i, i.piece.rect).insetBy(dx: -3, dy: -3), id = ObjectIdentifier(i.layer)
      guard r.contains(p), t - (kicked[id] ?? 0) > 0.7 else { continue }
      kicked[id] = t
      i.layer.add(Self.keyframes("transform.rotation.z", 4, Self.swing(clamp(vx * 0.006, -1.4, 1.4))), forKey: "burst")
    }
    // sweep the snow off the edge
    if speed > 25, t - lastSweep > 0.06, let e = DecorGeometry.edgeY(s, p.x), abs(p.y - (e + 3)) < 8 {
      lastSweep = t
      var hit = false
      for n in sweeps.indices {
        let it = sweeps[n].item, r = now(it, it.piece.rect)
        guard r.minX < p.x, p.x < r.maxX else { continue }
        let shift = r.minX - it.piece.rect.minX   // into the coordinates it was painted in
        sweeps[n].model.sweep(x: p.x - shift, from: sweptFrom.map { $0 - shift }, now: t)
        applySweep(n, now: t); hit = true
      }
      if hit { clumps(at: CGPoint(x: p.x, y: e + 3), vx: vx) }
      sweptFrom = p.x
    } else if t - lastSweep > 0.2 { sweptFrom = nil }
    // the train runs while the shelf is hovered
    if let tr = train, motionAllowedByHover {
      let hw = DecorGeometry.halfWidth(s) - 4, over = abs(p.x) < hw + 20 && p.y > s.height - 4 && p.y < tr.spec.y - (built!.height - s.height) + 8
      if over != overShelf { overShelf = over; over ? runTrain(hovered: true) : runTrain(hovered: false) }
    }
    // Santa waves when the pointer is over the parked sleigh
    if scene?.flight == .loop, flight == nil {
      let park = anchor(.park, s), k = SleighPark.scale
      let over = p.x > park.x - 2 && p.x < park.x + SleighPark.width * k + 2 && p.y > park.y - 24 * k && p.y < park.y + 3
      if over, !overSleigh, t - waveAt > 1.9 { waveAt = t; santaWave() }
      overSleigh = over
    }
    // everyday: the light follows the pointer
    if let spot = hotspot, near, motionAllowedByHover {
      CATransaction.begin(); CATransaction.setDisableActions(true)
      let h = DecorGeometry.halfWidth(s)
      spot.position = point(CGPoint(x: clamp(p.x, -h, h), y: s.height + (scene?.rim == .aurora ? 14 : 0)))
      spot.opacity = scene?.rim == .aurora ? 1 : 0.95
      CATransaction.commit()
    }
    for l in lenses where near {
      CATransaction.begin(); CATransaction.setDisableActions(true)
      l.spot.position = point(p); l.spot.opacity = 1
      CATransaction.commit()
    }
    return true
  }

  /// Hover reactions only need Reduce Motion off (they answer the user, so Low Power and Motion › Off still allow them).
  private var motionAllowedByHover: Bool { allowed && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

  private func leave() {
    inside = false; last = nil
    hoverLights(false)
    if overShelf { overShelf = false; runTrain(hovered: false) }
    overSleigh = false
    CATransaction.begin()
    if let spot = hotspot, let s = shown {
      if scene?.rim == .graphite { spot.position = point(CGPoint(x: -DecorGeometry.halfWidth(s) * 0.42, y: s.height)); spot.opacity = 0.55 } else { spot.opacity = 0 }
    }
    for l in lenses { l.spot.opacity = 0 }
    CATransaction.commit()
  }

  private func hoverLights(_ on: Bool) {
    guard on != lit else { return }
    lit = on
    for i in items {
      guard case .light = i.piece.motion else { continue }
      let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = i.layer.presentation()?.opacity ?? i.layer.opacity; a.duration = 0.3
      a.preferredFrameRateRange = Self.rate
      i.layer.opacity = on ? 0.9 : 0
      i.layer.add(a, forKey: "lit")
      if on { i.layer.removeAnimation(forKey: "amb") }
    }
  }

  /// The pointer pushed a soft, rounded dent into the snow: the strip's mask gets feathered elliptical dents (a smooth
  /// radial falloff, painted at the screen's scale), then fills back in over the next ~1.6 s as a cross-fade through a
  /// few frames. The mask goes away when it has healed: nothing at rest.
  private func applySweep(_ n: Int, now t: Double) {
    let (item, model) = sweeps[n], l = item.layer, r = item.piece.rect.intersection(bounds).integral
    guard let healed = model.healedAt, let b = built, healed > t else { return }
    let core = Pen.grad([(0, CGColor(gray: 1, alpha: 1)), (0.35, CGColor(gray: 1, alpha: 0.92)), (0.7, CGColor(gray: 1, alpha: 0.4)), (1, CGColor(gray: 1, alpha: 0))])
    func frame(_ at: Double) -> CGImage {
      let g = Pen(r.width, r.height, scale: scale, origin: r.origin)
      g.fill(P().rect(r.minX, r.minY, r.width, r.height), CGColor(gray: 1, alpha: 1))
      g.blend(.destinationOut)
      for h in model.holes {
        let w = model.width(h, at: at); guard w > 0.5 else { continue }
        let e = DecorGeometry.edgeY(b, h.x) ?? b.height, rx = w / 2 + 7, ry = 4.5   // neighbouring dents overlap: one smooth trough
        g.save(); g.translate(h.x, e + 1.5); g.scale(rx, ry)
        g.g.setAlpha(min(0.9, 0.3 + w / 16))
        g.g.drawRadialGradient(core, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [])
        g.restore()
      }
      return g.image
    }
    let steps = 5, span = healed - t
    let frames = (0...steps).map { frame(t + span * Double($0) / Double(steps)) }
    let mask = l.mask ?? { let m = CALayer(); m.frame = l.bounds; m.contentsScale = scale; l.mask = m; return m }()
    let a = CAKeyframeAnimation(keyPath: "contents")
    a.values = frames; a.duration = span; a.calculationMode = .linear; a.preferredFrameRateRange = Self.rate
    CATransaction.begin(); CATransaction.setDisableActions(true)
    mask.contents = frames.last; mask.add(a, forKey: "heal")
    CATransaction.commit()
    let token = healed
    Task { [weak self, weak l] in
      try? await Task.sleep(for: .seconds(span + 0.05))
      guard let self, let l, self.sweeps.indices.contains(n), self.sweeps[n].model.healedAt == token else { return }
      l.mask = nil   // healed: back to the plain still picture
    }
  }

  /// Snow knocked off the edge: a few small round flakes tumble off with gravity and fade.
  private func clumps(at p: CGPoint, vx: CGFloat) {
    let img = art.snowball
    for n in 0..<3 {
      let h = Rand.hash(CGFloat(n) * 3.7 + CGFloat(lastSweep.truncatingRemainder(dividingBy: 97)))
      let l = CALayer(); l.contents = img.image; l.contentsScale = art.s
      let d = 1.6 + 3.2 * h * h
      l.bounds = CGRect(x: 0, y: 0, width: d, height: d)
      let start = point(CGPoint(x: p.x + (h - 0.5) * 6, y: p.y + 1)), dx = vx * 0.1 + (h - 0.5) * 30, up = 8 + 24 * Rand.hash(CGFloat(n) + 5)
      l.position = start; l.opacity = 0
      let life = 0.9 + 0.5 * Double(h)
      let pos = Self.keyframes("position", life) { t in
        let t = CGFloat(t); return NSValue(point: CGPoint(x: start.x + dx * t, y: start.y - up * t - 160 * t * t))
      }
      let o = CAKeyframeAnimation(keyPath: "opacity"); o.values = [1, 1, 0]; o.keyTimes = [0, 0.55, 1]
      let spin = CABasicAnimation(keyPath: "transform.rotation.z"); spin.toValue = (h - 0.5) * 8
      let g = CAAnimationGroup(); g.animations = [pos, o, spin]; g.duration = life; g.preferredFrameRateRange = Self.rate
      ambientLayer.addSublayer(l); l.add(g, forKey: "fall")
      Task { [weak l] in try? await Task.sleep(for: .seconds(life + 0.1)); l?.removeFromSuperlayer() }
    }
  }

  private func santaWave() {
    let now = CACurrentMediaTime()
    for i in items {
      switch i.piece.motion {
      case .santa:   // the arm swings up beside his head and waves (the design's 1.9 s)
        i.layer.add(Self.keyframes("transform.rotation.z", 1.9) { t in
          let k = t / 1.9, w = Double(sstep(0, 0.15, CGFloat(k)) * (1 - sstep(0.8, 1, CGFloat(k))))
          return -w * (-0.8 + 0.38 * sin(t * 13) - 0.55)
        }, forKey: "burst")
      case .sparkle(let d) where i.group == .park:
        let a = CAKeyframeAnimation(keyPath: "opacity"); a.values = [0, 1, 0.3, 1, 0]; a.duration = 1.6; a.beginTime = now + d * 0.3
        a.preferredFrameRateRange = Self.rate; i.layer.add(a, forKey: "burst")
      default: break
      }
    }
  }

  // MARK: Christmas Complete: where the sleigh parks, the cloud under it

  /// The left edge of the first status-bar item right of the notch, from window frames (no names, no permission).
  private func measureStatusLeft() -> CGFloat? {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return nil }   // energy-ok: one read per rest of Christmas Complete, never on a timer
    let windows = list.compactMap { w -> (layer: Int, frame: CGRect)? in
      guard let layer = w[kCGWindowLayer as String] as? Int, layer == 25, let b = w[kCGWindowBounds as String] as? NSDictionary,
            let r = CGRect(dictionaryRepresentation: b as CFDictionary) else { return nil }
      return (layer, r)
    }
    let primary = NSScreen.screens.first?.frame.height ?? layout.screen.frame.maxY
    let screen = CGRect(x: layout.screen.frame.minX, y: primary - layout.screen.frame.maxY, width: layout.screen.frame.width, height: layout.screen.frame.height)
    return SleighPark.statusLeft(windows: windows, screen: screen, notchMidX: layout.core.midX, notchRight: layout.core.maxX)
  }

  private func cloudFor(_ s: ShapeSize) {
    let under = !SleighPark.spot(s, menuBar: menuBar, statusLeft: statusLeft, notch: layout.hasNotch).inMenuBar
    for i in items where i.piece.motion == .cloud && flight == nil {
      let to: Float = under ? 1 : 0
      guard i.layer.opacity != to else { continue }
      let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = i.layer.presentation()?.opacity ?? i.layer.opacity; a.duration = 0.25
      i.layer.opacity = to; i.layer.add(a, forKey: "fade")
    }
  }

  // MARK: The sleigh's fly-in (over the menu-bar background, behind menu titles and the island)
  /// While the sleigh flies, the parked one (its cloud, Santa, sparkles) is away: Christmas Complete fades its whole
  /// park group out, other looks hide the parked pieces. `fly()`'s landing brings them back.
  private func hideParked(fade: Bool) {
    if scene?.flight == .loop, let g = groups[.park] {
      for l in [g.back, g.front] where l.opacity != 0 {
        l.opacity = 0
        if fade { let f = CABasicAnimation(keyPath: "opacity"); f.fromValue = 1; f.duration = 0.3; l.add(f, forKey: "takeOff") }
      }
      return
    }
    for i in items where [.parked, .cloud, .santa].contains(i.piece.motion) || (i.group == .park && i.piece.motion != .still) { i.layer.isHidden = true }
  }

  /// The demo hook decides whether the next flight drops a present.
  static var demoPresent: Bool?

  private func fly() {
    guard flight == nil, let s = shown, let screen = NSScreen.screens.first(where: { $0.frame == layout.screen.frame }) else { return }
    let loop = scene?.flight == .loop
    let park = loop ? anchor(.park, s) : (scene?.sleighPark ?? .zero)
    if !loop && scene?.sleighPark == nil { return }
    let bandH: CGFloat = loop ? 170 : 140
    let band = CGRect(x: screen.frame.minX, y: screen.frame.maxY - bandH, width: screen.frame.width, height: bandH)
    let w = PassThroughPanel(frame: band, level: NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue - 1))
    flight = w
    let fx = layout.core.midX - band.minX, fh = band.height
    let toWindow = { (p: CGPoint) in CGPoint(x: p.x + fx, y: fh - p.y) }
    let r = CGRect(x: -2, y: -27, width: 66, height: 31), pen = Pen(r.width, r.height, scale: scale, origin: r.origin)
    Scenes.team(art, fly: true, santa: loop)(pen)
    let team = CALayer()
    team.contents = pen.image; team.contentsScale = scale
    team.bounds = CGRect(origin: .zero, size: r.size); team.anchorPoint = CGPoint(x: 2 / r.width, y: 4 / r.height)
    var duration = 3.6, pos: [NSValue] = [], rot: [Double] = [], sc: [Double] = [], drop: (tail: CGPoint, frame: Int)?
    if loop {
      let under = !SleighPark.spot(s, menuBar: menuBar, statusLeft: statusLeft, notch: layout.hasNotch).inMenuBar
      let f = Self.swoop(s: s, park: park, under: under, present: Self.demoPresent ?? SleighFlight.dropsPresent())
      Self.demoPresent = nil
      duration = f.duration; pos = f.pos.map { NSValue(point: toWindow($0)) }; rot = f.rot; sc = f.sc; drop = f.drop.map { (f.pos[$0], $0) }
    } else {
      let A = CGPoint(x: -480, y: 70), B = CGPoint(x: -230, y: -38), C = CGPoint(x: park.x - 150, y: -14), D = park
      func bez(_ u: CGFloat) -> CGPoint {
        let v = 1 - u
        return CGPoint(x: v * v * v * A.x + 3 * v * v * u * B.x + 3 * v * u * u * C.x + u * u * u * D.x, y: v * v * v * A.y + 3 * v * v * u * B.y + 3 * v * u * u * C.y + u * u * u * D.y)
      }
      let ease = { (u: CGFloat) -> CGFloat in u < 0.5 ? 4 * u * u * u : 1 - pow(-2 * u + 2, 3) / 2 }
      let n = Int(duration * 30)
      for i in 0...n {
        let u = CGFloat(i) / CGFloat(n), e = ease(u), p = bez(e), q = bez(min(1, e + 0.01))
        pos.append(NSValue(point: toWindow(p)))
        rot.append(Double(clamp(-atan2(q.y - p.y, q.x - p.x), -0.35, 0.35) * (u > 0.9 ? (1 - u) / 0.1 : 1)))
        sc.append(1)
      }
    }
    team.position = pos.last!.pointValue
    let move = CAKeyframeAnimation(keyPath: "position"); move.values = pos
    let turn = CAKeyframeAnimation(keyPath: "transform.rotation.z"); turn.values = rot
    let size = CAKeyframeAnimation(keyPath: "transform.scale"); size.values = sc
    team.transform = CATransform3DMakeScale(CGFloat(sc.last!), CGFloat(sc.last!), 1)
    let trail = CAEmitterLayer()
    trail.frame = w.host.bounds; trail.emitterShape = .point
    let dust = CAEmitterCell(); dust.contents = art.flake((255, 220, 150)).image; dust.birthRate = 45; dust.lifetime = 1.3; dust.lifetimeRange = 0.4
    dust.velocity = 4; dust.yAcceleration = -6; dust.scale = 0.4 / art.s; dust.scaleRange = 0.2 / art.s; dust.alphaSpeed = -0.8
    trail.emitterCells = [dust]
    let trailMove = CAKeyframeAnimation(keyPath: "emitterPosition"); trailMove.values = pos.map { v in NSValue(point: CGPoint(x: v.pointValue.x + 2, y: v.pointValue.y + 3)) }
    for a in [move, turn, size, trailMove] { a.duration = duration; a.calculationMode = .linear; a.preferredFrameRateRange = Self.rate }
    CATransaction.begin(); CATransaction.setDisableActions(true)
    hideParked(fade: loop)
    w.host.addSublayer(trail); w.host.addSublayer(team)
    if let drop { w.host.addSublayer(present(from: drop.tail, at: Double(drop.frame) / 30, sc: sc[drop.frame], s: s, toWindow: toWindow)) }
    CATransaction.setCompletionBlock { [weak self, weak w] in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.groups[.park].map { $0.back.opacity = 1; $0.front.opacity = 1 }   // lands: the flying team ends exactly on the spot
        for i in self.items where i.layer.isHidden {
          i.layer.isHidden = false; let f = CABasicAnimation(keyPath: "opacity"); f.fromValue = 0; f.duration = 0.25; i.layer.add(f, forKey: "land")
        }
        trail.birthRate = 0
        w?.close(); self.flight = nil
        if loop { self.santaWave() }
        if let s = self.shown { self.cloudFor(s) }
      }
    }
    if loop {   // the parked sleigh fades away first (0.3 s), then this one fades in on the left: only ever one sleigh
      for l in [team, trail] { let f = CAKeyframeAnimation(keyPath: "opacity"); f.values = [0, 0, 1]; f.keyTimes = [0, 0.46, 1]; f.duration = 0.65; l.add(f, forKey: "in") }
    }
    team.add(move, forKey: "fly"); team.add(turn, forKey: "turn"); team.add(size, forKey: "size"); trail.add(trailMove, forKey: "fly")
    CATransaction.commit()
    w.orderFrontRegardless()
  }

  /// The present drop: a tiny gift leaves the sack as the sleigh climbs under the island, carries up and taps the island's
  /// lower edge, bounces off, tumbles and fades (one finite animation inside the flight's).
  private func present(from tail: CGPoint, at t0: Double, sc: Double, s: ShapeSize, toWindow: (CGPoint) -> CGPoint) -> CALayer {
    let pen = Pen(7, 8, scale: scale)
    Art.giftBox(pen, 1, 1.6, 5, 5.6, ["#ff8a8a", "#d81e32", "#7a0614"], Art.goldMetal, "#f4d68a")
    let l = CALayer(); l.contents = pen.image; l.contentsScale = scale; l.bounds = CGRect(x: 0, y: 0, width: 7, height: 8); l.opacity = 0
    let up = 0.42, life = up + 1.0
    let path = Self.keyframes("position", life) { t in NSValue(point: toWindow(Self.presentAt(t, tail: tail, sc: sc, s: s))) }
    let spin = Self.keyframes("transform.rotation.z", life) { t in t < up ? sin(t * 20) * 0.15 : -(t - up) * 3.2 }
    let o = CAKeyframeAnimation(keyPath: "opacity"); o.values = [0, 1, 1, 0]; o.keyTimes = [0, 0.06, NSNumber(value: (up + 0.35) / life), 1]
    let g = CAAnimationGroup(); g.animations = [path, spin, o]; g.duration = life; g.beginTime = CACurrentMediaTime() + t0; g.preferredFrameRateRange = Self.rate
    l.add(g, forKey: "drop")
    return l
  }

  /// The present `t` s after it leaves the sack (island-local): up to the island's lower edge in 0.42 s, then off it.
  static func presentAt(_ t: Double, tail: CGPoint, sc: Double, s: ShapeSize) -> CGPoint {
    let k = CGFloat(sc), start = CGPoint(x: tail.x + 14 * k, y: tail.y - 11 * k), up = 0.42   // the sack
    let hit = CGPoint(x: max(start.x + 16, -s.width / 2 + 18), y: s.height + 4)
    if t < up { let e = CGFloat(t / up), q = 1 - (1 - e) * (1 - e); return CGPoint(x: mix(start.x, hit.x, e), y: mix(start.y, hit.y, q)) }
    let d = CGFloat(t - up); return CGPoint(x: hit.x + 14 * d, y: hit.y + 16 * d + 85 * d * d)
  }

  /// Christmas Complete's flight, sampled at 30 fps: in from the left, a dip low under the island, a climb to the spot.
  /// The team's tail spot (island-local, y down), tilt (window sense), size and, with a present, the frame it leaves the
  /// sack. Over the menu bar it only ever passes behind the island (or through the measured empty gap it parks in).
  static func swoop(s: ShapeSize, park: CGPoint, under: Bool, present: Bool) -> (duration: Double, pos: [CGPoint], rot: [Double], sc: [Double], drop: Int?) {
    let H = s.height, duration = 6.0, n = Int(duration * 30)
    let k = under ? [CGPoint(x: -490, y: 84), CGPoint(x: -270, y: 100), CGPoint(x: -60, y: H + 76), CGPoint(x: park.x - 90, y: park.y + 7), CGPoint(x: park.x - 45, y: park.y + 1), park]
      : [CGPoint(x: -490, y: 84), CGPoint(x: -270, y: 100), CGPoint(x: -50, y: H + 84), CGPoint(x: 22, y: H + 22), CGPoint(x: park.x - 60, y: park.y - 3), park]
    // A Catmull-Rom curve through `k`, flown at an even cruise that brakes evenly into the spot.
    let m = 40
    var pts: [CGPoint] = []
    for i in 0..<(k.count - 1) {
      let a = k[max(0, i - 1)], b = k[i], c = k[i + 1], d = k[min(k.count - 1, i + 2)]
      for j in 0..<m {
        let t = CGFloat(j) / CGFloat(m), t2 = t * t, t3 = t2 * t
        func cr(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> CGFloat { 0.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t2 + (3 * b - a - 3 * c + d) * t3) }
        pts.append(CGPoint(x: cr(a.x, b.x, c.x, d.x), y: cr(a.y, b.y, c.y, d.y)))
      }
    }
    pts.append(k.last!)
    var len: [CGFloat] = [0], time: [CGFloat] = [0]
    for j in 1..<pts.count { len.append(len[j - 1] + hypot(pts[j].x - pts[j - 1].x, pts[j].y - pts[j - 1].y)) }
    for j in 1..<pts.count { time.append(time[j - 1] + (len[j] - len[j - 1]) / max(0.02, min(1, ((1 - (len[j] + len[j - 1]) / 2 / len.last!) / 0.3).squareRoot()))) }
    var pos: [CGPoint] = [], j = 0
    for i in 0...n {
      let t = time.last! * CGFloat(i) / CGFloat(n)
      while j < pts.count - 2 && time[j + 1] < t { j += 1 }
      let e = clamp((t - time[j]) / max(1e-6, time[j + 1] - time[j]))
      pos.append(CGPoint(x: mix(pts[j].x, pts[j + 1].x, e), y: mix(pts[j].y, pts[j + 1].y, e)))
    }
    // Tilt along the path (gently, less when slow, level for the landing), then softened.
    let d = (0...n).map { i in CGPoint(x: pos[min(n, i + 1)].x - pos[max(0, i - 1)].x, y: pos[min(n, i + 1)].y - pos[max(0, i - 1)].y) }
    let top = d.map { hypot($0.x, $0.y) }.max() ?? 1
    let raw = (0...n).map { i in clamp(atan2(-d[i].y, d[i].x), -0.42, 0.42) * min(1, hypot(d[i].x, d[i].y) / (0.35 * top)) * (1 - sstep(0.8, 1, CGFloat(i) / CGFloat(n))) }
    let rot = (0...n).map { i in Double((max(0, i - 4)...min(n, i + 4)).map { raw[$0] }.reduce(0, +) / CGFloat(min(n, i + 4) - max(0, i - 4) + 1)) }
    let sc = (0...n).map { i in Double(mix(1, SleighPark.scale, sstep(0.72, 1, CGFloat(i) / CGFloat(n)))) }
    let low = pos.indices.max { pos[$0].y < pos[$1].y }!
    let drop = present ? pos.indices.first { $0 > low && pos[$0].y < H + 46 } : nil   // as it climbs under the island
    return (duration, pos, rot, sc, drop)
  }

  // MARK: Christmas Complete: ornaments fly in and land on their hooks

  private func flyIn() {
    let now = CACurrentMediaTime()
    for i in items {
      guard let f = i.piece.from else { continue }
      let to = i.piece.pivot, k = i.piece.motion
      let d = i.piece.delay, dur = 3.0
      let c1 = CGPoint(x: mix(f.x, to.x, 0.3), y: max(52, f.y - 34)), c2 = CGPoint(x: mix(f.x, to.x, 0.75), y: to.y + 46)
      let pos = Self.keyframes("position", dur) { t in
        let u = CGFloat(t / dur), e = u < 0.5 ? 4 * u * u * u : 1 - pow(-2 * u + 2, 3) / 2, v = 1 - e
        let p = CGPoint(x: v * v * v * f.x + 3 * v * v * e * c1.x + 3 * v * e * e * c2.x + e * e * e * to.x,
                        y: v * v * v * f.y + 3 * v * v * e * c1.y + 3 * v * e * e * c2.y + e * e * e * to.y)
        let sw = pow(1 - e, 1.5) * 14, ph = u * 9 + CGFloat(d) * 5
        return NSValue(point: CGPoint(x: p.x + cos(ph) * sw - to.x, y: -(p.y + sin(ph) * sw * 0.6 - to.y)))
      }
      pos.isAdditive = true
      let rot = Self.keyframes("transform.rotation.z", dur) { t in let u = t / dur; return -sin(u * 12) * 0.5 * (1 - u) }
      let o = CAKeyframeAnimation(keyPath: "opacity"); o.values = [0, 1, 1]; o.keyTimes = [0, 0.08, 1]
      let g = CAAnimationGroup(); g.animations = [pos, rot, o]; g.duration = dur; g.beginTime = now + d; g.fillMode = .backwards
      g.preferredFrameRateRange = Self.rate
      i.layer.add(g, forKey: "flyIn")
      if case .swing = k {
        let land = Self.keyframes("transform.rotation.z", 4, Self.swing(1.1)); land.beginTime = now + d + dur
        i.layer.add(land, forKey: "land")
      }
    }
  }

  // MARK: The train

  private func trainLayer(_ clip: CGRect, _ t: TrainSpec) -> CALayer {
    let box = CALayer(); box.frame = frame(clip); box.masksToBounds = true
    let r = CGRect(x: t.park - 2, y: t.y - 0.6 - 15 * t.scale, width: 58 * t.scale + 4, height: 16 * t.scale + 2)
    let pen = Pen(r.width, r.height, scale: scale, origin: r.origin)
    pen.translate(t.park, t.y - 0.6); pen.scale(t.scale, t.scale); Self.drawTrain(pen, art, wheels: false)
    let body = CALayer(); body.contents = pen.image; body.contentsScale = scale
    let bf = frame(r); body.frame = CGRect(x: bf.minX - box.frame.minX, y: bf.minY - box.frame.minY, width: bf.width, height: bf.height)
    var wheels: [CALayer] = []
    for (x, y, rr) in Self.wheels {
      let wl = CALayer(), sp = art.wheel(rr)
      wl.contents = sp.image; wl.contentsScale = art.s
      let c = point(CGPoint(x: t.park + x * t.scale, y: t.y - 0.6 + y * t.scale))
      wl.bounds = CGRect(x: 0, y: 0, width: sp.size.width * t.scale, height: sp.size.height * t.scale)
      wl.position = CGPoint(x: c.x - bf.minX, y: c.y - bf.minY)
      body.addSublayer(wl); wheels.append(wl)
    }
    let steam = CAEmitterLayer()
    let chimney = CGPoint(x: (34.8 + 13.7) * t.scale + 2, y: body.bounds.height - 1 - (0.6 + 15 * t.scale - 15.5 * t.scale))
    steam.frame = body.bounds; steam.emitterPosition = CGPoint(x: chimney.x, y: body.bounds.height); steam.emitterShape = .point
    let puff = CAEmitterCell(); puff.contents = art.flake(Art.col["cool"]!).image; puff.birthRate = 7; puff.lifetime = 1.2
    puff.velocity = 14; puff.emissionLongitude = .pi / 2; puff.emissionRange = 0.4; puff.scale = 0.5 / art.s; puff.scaleSpeed = 1.1 / art.s
    puff.alphaSpeed = -0.75
    steam.emitterCells = [puff]; steam.birthRate = 0
    body.addSublayer(steam)
    box.addSublayer(body)
    train = (body, wheels, t, steam)
    run = TrainRun()
    return box
  }
  /// Wheel centres and radii in the train's own units.
  static let wheels: [(CGFloat, CGFloat, CGFloat)] = [
    (2.6, -1.3, 1.3), (8.4, -1.3, 1.3), (14.2, -1.3, 1.3), (20, -1.3, 1.3), (25.8, -1.3, 1.3), (31.6, -1.3, 1.3),   // cars, 11.6 apart
    (38.8, -1.9, 1.9), (45.4, -1.4, 1.4), (48.8, -1.4, 1.4),                                                        // engine
  ]
  /// Three cars of presents and the engine, origin at the rear on the rail, facing right.
  static func drawTrain(_ g: Pen, _ art: Art, wheels: Bool) {
    for i in 0..<3 {
      let cx = CGFloat(i) * 11.6
      g.put(art.car(i), cx, 0); g.fill(P().rect(cx + 10.4, -2.6, 1.4, 0.5), hex("#2a0a0e"))
    }
    g.put(art.loco, 34.8, 0)
    if wheels { for (x, y, r) in Self.wheels { g.put(art.wheel(r), x, y) } }
    g.save(); g.blend(.plusLighter)
    g.glow(Art.col["warm"]!, 38.7, -6.1, 10, 8, 0.55); g.glow(Art.col["candle"]!, 52.4, -7.6, 8, 8, 0.8); g.glow(Art.col["warm"]!, 56.8, -7, 26, 10, 0.18)
    g.restore()
  }

  /// One calm lap (the interval, an event).
  private func lap() {
    guard train != nil, !overShelf else { return }
    let t = CACurrentMediaTime()
    guard !(t < run.end) else { return }
    plan(stopAt: run.phase(t).rounded(.down) + 1)
  }

  /// Hovered: keep going round; the pointer left: finish this lap and stop at the park spot.
  private func runTrain(hovered: Bool) {
    guard train != nil else { return }
    let t = CACurrentMediaTime(), p = run.phase(t)
    if hovered { plan(stopAt: p + 100, horizon: 60) }
    else if t < run.end { plan(stopAt: (p + 0.12).rounded(.up)) }
  }

  private func plan(stopAt: Double, horizon: Double = 60) {
    guard let (body, wheels, spec, steam) = train else { return }
    let tw = 54 * spec.scale, L = Double((spec.x1 - spec.x0) + tw), t = CACurrentMediaTime()
    run.plan(now: t, stopAt: stopAt, lap: L, horizon: horizon)
    func x(_ p: Double) -> Double {
      let f = p - p.rounded(.down)
      let v = (Double(spec.park - spec.x0) + f * L + Double(tw)).truncatingRemainder(dividingBy: L)
      return Double(spec.x0) + v - Double(tw) - Double(spec.park)
    }
    // Out to the right, through the tunnel, back in from the left: the jump happens hidden, at one instant.
    var times: [NSNumber] = [], values: [Double] = [], spin: [Double] = []
    let n = run.samples.count - 1, dur = max(TrainRun.dt, Double(n) * TrainRun.dt)
    for (i, p) in run.samples.enumerated() {
      let u = n == 0 ? 1 : Double(i) / Double(n), v = x(p)
      if let lastV = values.last, v < lastV - 1 {
        times += [NSNumber(value: u), NSNumber(value: u)]; values += [Double(spec.x1 - spec.park) + 1, Double(spec.x0 - tw - spec.park)]
        spin += [spin.last!, spin.last!]
      }
      times.append(NSNumber(value: u)); values.append(v); spin.append(-p * L / Double(1.4 * spec.scale) * 0.7)
    }
    let a = CAKeyframeAnimation(keyPath: "transform.translation.x")
    a.values = values; a.keyTimes = times; a.duration = dur; a.calculationMode = .linear; a.preferredFrameRateRange = Self.rate
    CATransaction.begin(); CATransaction.setDisableActions(true)
    body.setValue(values.last!, forKeyPath: "transform.translation.x")
    body.add(a, forKey: "lap")
    for w in wheels {
      let s = CAKeyframeAnimation(keyPath: "transform.rotation.z"); s.values = spin; s.keyTimes = times; s.duration = dur; s.preferredFrameRateRange = Self.rate
      w.setValue(spin.last!, forKeyPath: "transform.rotation.z"); w.add(s, forKey: "lap")
    }
    steam.birthRate = 1
    CATransaction.commit()
    runEnd?.cancel()
    runEnd = Task { [weak self, weak steam] in
      try? await Task.sleep(for: .seconds(dur))
      guard !Task.isCancelled, let self else { return }
      steam?.birthRate = 0
      if self.overShelf { self.runTrain(hovered: true) }   // still hovered after a minute: keep going
    }
  }

  // MARK: Settings thumbnails

  /// The closed notch wearing `theme` on a dusk sky: `size` pt around the notch.
  static func thumbnail(_ theme: ThemeChoice, art: Art, shape s: ShapeSize = ShapeSize(width: 185, height: 32, topRadius: 6, bottomRadius: 12),
                        size: CGSize, scale: CGFloat, sky: Bool = true, island: CGImage? = nil) -> CGImage {
    let r = CGRect(x: -size.width / 2, y: 0, width: size.width, height: size.height)
    let g = Pen(r.width, r.height, scale: scale, origin: r.origin)
    if sky {
      g.fill(P().rect(r.minX, 0, r.width, r.height), lin(0, 0, 0, r.height, hexStops([(0, "#05080f"), (0.4, "#0d1a2e"), (1, "#1c3352")])))
      g.fill(P().rect(r.minX, 0, r.width, 32), rgba(255, 255, 255, 0.06))
    }
    let sc = theme.decorated ? Scenes.build(theme, shape: s, menuBar: 32, art: art) : nil
    let outline = P(); outline.p.addPath(islandPath(in: CGRect(x: -s.width / 2, y: 0, width: s.width, height: s.height), top: s.topRadius, bottom: s.bottomRadius),
                                         transform: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: s.height))
    func pieces(back: Bool) {
      for p in sc?.pieces ?? [] where p.back == back && !p.lens {
        switch (p.kind, p.motion) {
        case (_, .sparkle), (_, .light), (_, .cloud): continue
        case _ where p.shared != nil: continue
        case (.paint(let d), _):
          g.save()
          if p.tint != nil { g.g.beginTransparencyLayer(auxiliaryInfo: nil) }
          d(g); g.blur = 0
          if p.tint != nil {
            g.blend(.sourceIn); g.fill(P().rect(r.minX, 0, r.width, r.height), lin(-s.width / 2 - 50, 0, s.width / 2 + 50, 0, [(0, defaultPalette[0]), (0.5, defaultPalette[1]), (1, defaultPalette[2])]))
            g.g.endTransparencyLayer()
          }
          g.restore()
        case (.glow(let c, let a), _): g.save(); g.blend(.plusLighter); g.glow(c, p.rect.midX, p.rect.midY, p.rect.width, p.rect.height, a); g.restore()
        case (.train(let t), _): g.save(); g.translate(t.park, t.y - 0.6); g.scale(t.scale, t.scale); drawTrain(g, art, wheels: true); g.restore()
        }
      }
    }
    pieces(back: true)
    if let island {   // App Store snapshots: the real island with its widgets, `size` pt, between the back and front pieces
      g.save(); g.translate(r.minX, r.height); g.scale(1, -1); g.g.draw(island, in: CGRect(origin: .zero, size: size)); g.restore()
    } else { g.fill(outline, hex("#000000")) }
    pieces(back: false)
    let rimLine = P(); rimLine.p.addPath(rim(CGRect(x: -s.width / 2, y: 0, width: s.width, height: s.height), s), transform: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: s.height))
    switch sc?.rim {
    case .aurora: g.stroke(rimLine, lin(-s.width / 2, 0, s.width / 2, 0, [(0, defaultPalette[0]), (1, defaultPalette[2])]), 0.9)
    case .graphite: g.stroke(rimLine, rgba(255, 255, 255, 0.22), 0.7)
    default: break
    }
    return g.image
  }
}
