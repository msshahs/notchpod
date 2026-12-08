import AppKit
import NotchpodCore

#if DEBUG
// `--snapshots dir --themefit`: Christmas Complete on the built-in notch and on an external display's pill (Show and
// Only on hover, 1× and 2×) through rest, peek, open, close and a pop-up, frame by frame along the springs, one sheet
// per theme. Replays `Decor`'s rules offscreen (paint for `built`, move each group by its anchor's offset, repaint at
// rest), so a piece that drifts off the island shows here first. No window is shown.
extension Snapshot {
  @MainActor static func themeFit(to dir: URL) {
    let notch = ScreenInfo(id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 949),
                           safeAreaTop: 32, auxLeftWidth: 663.5, auxRightWidth: 663.5, isBuiltin: true)
    let lg = ScreenInfo(id: 4, frame: CGRect(x: 0, y: 0, width: 3440, height: 1440), visibleFrame: CGRect(x: 0, y: 0, width: 3440, height: 1410),
                        safeAreaTop: 0, auxLeftWidth: nil, auxRightWidth: nil, isBuiltin: false)
    func layout(_ s: ScreenInfo, pill: Bool) -> IslandLayout {
      let h = s.notchRect?.height ?? max(s.menuBarHeight, IslandLayout.fallbackHeight)
      return IslandLayout(screen: s, config: IslandConfig(openSize: IslandSize.compact.openSize(for: WidgetLayout([.music]), notchHeight: h), restPill: pill))
    }
    let cases: [(String, IslandLayout, CGFloat)] = [("notch 2x", layout(notch, pill: true), 2), ("pill show 1x", layout(lg, pill: true), 1),
                                                     ("pill show 2x", layout(lg, pill: true), 2), ("pill hover 1x", layout(lg, pill: false), 1)]
    let looks = (ProcessInfo.processInfo.environment["LOOKS"] ?? "A,3,3a,3b,3c,4").split(separator: ",").compactMap { ChristmasLook(rawValue: String($0)) }
    for look in looks {
      let cols = cases.map { name, l, sc in var sim = ThemeFitSim(theme: .christmas(look), layout: l, scale: sc); return (name, sim.frames()) }
      sheet(cols, to: dir.appendingPathComponent("themefit-\(look.rawValue).png"))
    }
    print("theme fit sheets written to \(dir.path)")
  }

  /// Columns of labelled frames, side by side, at 2× pixels.
  @MainActor static func sheet(_ cols: [(String, [(String, CGImage, CGFloat)])], to url: URL) {
    let cw: CGFloat = 520, rh: CGFloat = 150, label: CGFloat = 16, S: CGFloat = 2
    let rows = cols.map(\.1.count).max() ?? 0
    let W = cw * CGFloat(cols.count), H = (rh + label) * CGFloat(rows) + 24
    let ctx = CGContext(data: nil, width: Int(W * S), height: Int(H * S), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: S, y: S)
    ctx.setFillColor(CGColor(gray: 0.12, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white]
    for (c, col) in cols.enumerated() {
      let x0 = CGFloat(c) * cw
      (col.0 as NSString).draw(at: CGPoint(x: x0 + 8, y: H - 18), withAttributes: attrs)
      for (r, f) in col.1.enumerated() {
        let top = H - 24 - CGFloat(r) * (rh + label)
        (f.0 as NSString).draw(at: CGPoint(x: x0 + 8, y: top - 14), withAttributes: attrs)
        let w = CGFloat(f.1.width) / f.2, h = CGFloat(f.1.height) / f.2
        ctx.draw(f.1, in: CGRect(x: x0 + (cw - w) / 2, y: top - label - h, width: w, height: h))
      }
    }
    NSGraphicsContext.restoreGraphicsState()
    try? NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])?.write(to: url)
  }
}

/// `Decor`'s placement rules without windows: `built` is the shape the pictures are painted for, every group moves by
/// its anchor's offset from there, and `DecorRepaint` decides when to repaint.
@MainActor struct ThemeFitSim {
  let theme: ThemeChoice, layout: IslandLayout, scale: CGFloat
  var built: ShapeSize?, scene: Scene?
  init(theme: ThemeChoice, layout: IslandLayout, scale: CGFloat) { self.theme = theme; self.layout = layout; self.scale = scale }
  var menuBar: CGFloat { max(layout.screen.menuBarHeight, layout.core.height) }

  mutating func frames() -> [(String, CGImage, CGFloat)] {
    let l = layout, closed = l.shape(.closed), peek = l.shape(.peek), open = l.shape(.open), wing = l.wingShape(side: 120)
    var out: [(String, CGImage, CGFloat)] = []
    var shown = closed
    settle(closed)
    out.append(("rest", draw(closed, closed, 1), scale))
    func go(_ name: String, _ to: ShapeSize, _ token: SpringToken, _ ts: [Double], _ state: IslandState) {
      if DecorRepaint.before(state, to, built: built) { rebuild(to) }
      for t in ts { out.append(("\(name) t=\(String(format: "%.2f", t))", draw(shown, to, spring(token, t)), scale)) }
      shown = to
    }
    go("peek", peek, Motion.press, [0.08, 0.4], .peek); settle(peek, peek: true)
    go("open", open, Motion.grow, [0.06, 0.14, 0.25, 0.6], .open); settle(open)
    go("close", closed, Motion.collapse, [0.06, 0.14, 0.25], .closed); settle(closed)
    out.append(("rest again", draw(closed, closed, 1), scale))
    go("pop-up", wing, Motion.grow, [0.1, 0.6], .wing); settle(wing)
    go("pop-up ends", closed, Motion.collapse, [0.1, 0.25], .closed); settle(closed)
    out.append(("rest after pop-up", draw(closed, closed, 1), scale))
    return out
  }

  func spring(_ token: SpringToken, _ t: Double) -> CGFloat {
    let a = CASpringAnimation(perceptualDuration: token.duration, bounce: token.bounce)
    let w0 = (a.stiffness / a.mass).squareRoot(), z = a.damping / (2 * (a.stiffness * a.mass).squareRoot())
    if z >= 1 { return CGFloat(1 - exp(-w0 * t) * (1 + w0 * t)) }
    let wd = w0 * (1 - z * z).squareRoot()
    return CGFloat(1 - exp(-z * w0 * t) * (cos(wd * t) + z * w0 / wd * sin(wd * t)))
  }

  mutating func settle(_ s: ShapeSize, peek: Bool = false) {
    guard s.width > 0, !peek, scene == nil || !DecorRepaint.close(s, built) else { return }
    rebuild(s)
  }
  mutating func rebuild(_ s: ShapeSize) {
    built = s; scene = Scenes.build(theme, shape: s, menuBar: menuBar, art: Decor.art(scale), statusLeft: nil, notch: layout.hasNotch)
  }

  static func lerp(_ a: ShapeSize, _ b: ShapeSize, _ v: CGFloat) -> ShapeSize {
    func m(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * v }
    return ShapeSize(width: m(a.width, b.width), height: m(a.height, b.height), topRadius: m(a.topRadius, b.topRadius), bottomRadius: m(a.bottomRadius, b.bottomRadius))
  }

  /// One frame `v` of the way from `a` to `b` (both drawn with the pictures painted for `built`).
  func draw(_ a: ShapeSize, _ b: ShapeSize, _ v: CGFloat) -> CGImage {
    let cur = Self.lerp(a, b, v), W: CGFloat = 520, H: CGFloat = 150, mb = layout.screen.menuBarHeight
    let pen = Pen(W, H, scale: scale, origin: CGPoint(x: -W / 2, y: 0))
    pen.fill(P().rect(-W / 2, 0, W, H), lin(0, 0, 0, H, hexStops([(0, "#7a2a2a"), (1, "#c0503a")])))
    if mb > 0 { pen.fill(P().rect(-W / 2, 0, W, mb), rgba(255, 255, 255, 0.10)) }
    func outline(_ s: ShapeSize) -> P {
      let p = P(); p.p.addPath(islandPath(in: CGRect(x: -s.width / 2, y: 0, width: s.width, height: s.height), top: s.topRadius, bottom: s.bottomRadius),
                               transform: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: s.height)); return p
    }
    if cur.width > 0 { pen.fill(outline(cur), rgba(0, 0, 0, 1)) }
    guard let b0 = built, let sc = scene, cur.width > 0 || b.width > 0 else { return pen.image }
    // Decor's window: the panel plus 130 pt each side and 110 below; nothing paints past it.
    let pf = layout.panelFrame, ox = layout.core.midX - (pf.minX - 130)
    let bounds = CGRect(x: -ox, y: 0, width: pf.width + 260, height: pf.height + 110)
    func anchor(_ g: DecorGroup, _ s: ShapeSize) -> CGPoint { g.anchor(s, menuBar: menuBar, notch: layout.hasNotch) }
    func offset(_ g: DecorGroup) -> CGVector {
      let pa = anchor(g, a), pb = anchor(g, b), p0 = anchor(g, b0)
      return CGVector(dx: pa.x + (pb.x - pa.x) * v - p0.x, dy: pa.y + (pb.y - pa.y) * v - p0.y)
    }
    let hatOn = HatSpot.visible(b), under = !SleighPark.spot(b, menuBar: menuBar, statusLeft: nil, notch: layout.hasNotch).inMenuBar
    let m = DecorGroup.overlap
    if b.width == 0 { pen.alpha(max(0, 1 - 2 * v)) }   // Only on hover: the decorations fade out with the island
    for back in [true, false] {
      for p in sc.pieces where p.back == back {
        switch p.motion { case .sparkle, .light: continue; case .cloud where !under: continue; default: break }
        if p.shared != nil || p.lens { continue }
        var parts: [(DecorGroup, CGRect)] = []
        if let g = p.group { parts = [(g, p.rect)] }
        else if p.rect.maxX <= 1 { parts = [(.left, p.rect)] }
        else if p.rect.minX >= -1 { parts = [(.right, p.rect)] }
        else if p.rect.width <= 120 { parts = [(.centre, p.rect)] }
        else if case .paint = p.kind {
          parts = [(.left, p.rect.intersection(CGRect(x: -1e4, y: -1e4, width: 1e4 + m, height: 2e4))), (.right, p.rect.intersection(CGRect(x: -m, y: -1e4, width: 1e4 + m, height: 2e4)))]
        } else { parts = [(.centre, p.rect)] }
        for (g, r0) in parts {
          if g == .hat && !hatOn { continue }
          let r = r0.intersection(bounds).integral, d = offset(g)
          guard !r.isEmpty else { continue }
          pen.save()
          if g == .left { pen.clip(P().rect(-W, -H, W, 3 * H)) }   // the halves' wrappers are clipped at the centre line
          if g == .right { pen.clip(P().rect(0, -H, W, 3 * H)) }
          if back, cur.width > 0 { let cut = outline(cur); cut.p.addRect(CGRect(x: -W, y: -H, width: 3 * W, height: 3 * H)); pen.clip(cut, evenOdd: true) }
          pen.translate(d.dx, d.dy)
          switch p.kind {
          case .paint(let f):
            let outside = outline(b0); outside.p.addRect(r.insetBy(dx: -1, dy: -1))
            pen.clip(outside, evenOdd: true); pen.clip(P().rect(r.minX, r.minY, r.width, r.height)); f(pen); pen.blur = 0
          case .glow(let c, let a):
            pen.clip(P().rect(-W, menuBar - d.dy, 3 * W, 3 * H)); pen.blend(.plusLighter); pen.glow(c, p.rect.midX, p.rect.midY, p.rect.width, p.rect.height, a)
          case .train: break
          }
          pen.restore()
        }
      }
    }
    return pen.image
  }
}
#endif
