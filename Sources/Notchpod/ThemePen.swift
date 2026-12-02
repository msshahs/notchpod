import CoreGraphics
import Foundation
import IOSurface

// A small Canvas-2D-style painter over CoreGraphics, so the Christmas art reads like the approved design it was
// ported from: y-down points, gradients, soft (blurred) fills, additive light. Everything is drawn in code at the
// screen's scale: no image files, crisp on every display.

typealias Stops = [(CGFloat, CGColor)]

enum Ink {
  case color(CGColor)
  case linear(CGPoint, CGPoint, Stops)
  case radial(CGPoint, CGFloat, CGPoint, CGFloat, Stops)
}

private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

/// "#rrggbb"
func hex(_ s: String, _ a: CGFloat = 1) -> CGColor {
  let v = UInt32(s.dropFirst(), radix: 16) ?? 0
  return CGColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: a)
}
func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat) -> CGColor { CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a) }
typealias RGB = (CGFloat, CGFloat, CGFloat)
func rgba(_ c: RGB, _ a: CGFloat) -> CGColor { rgba(c.0, c.1, c.2, a) }
func lin(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ s: Stops) -> Ink { .linear(CGPoint(x: x0, y: y0), CGPoint(x: x1, y: y1), s) }
func rad(_ x0: CGFloat, _ y0: CGFloat, _ r0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ r1: CGFloat, _ s: Stops) -> Ink {
  .radial(CGPoint(x: x0, y: y0), r0, CGPoint(x: x1, y: y1), r1, s)
}
func hexStops(_ s: [(CGFloat, String)]) -> Stops { s.map { ($0.0, hex($0.1)) } }

// Seeded randomness and value noise, identical to the design's, so strips come out the same every time.
enum Rand {
  nonisolated(unsafe) static var seed = 7   // main thread only (art is painted on the main thread)
  static func next() -> CGFloat { seed = (seed * 16807) % 2147483647; return CGFloat(seed) / 2147483647 }
  static let table: [CGFloat] = { seed = 7; return (0..<512).map { _ in next() } }()
  static func noise(_ x: CGFloat) -> CGFloat {
    let i = Int(floor(x)), f = x - floor(x), u = f * f * (3 - 2 * f)
    return mix(table[i & 511], table[(i + 1) & 511], u)
  }
  static func fbm(_ x: CGFloat) -> CGFloat { noise(x) * 0.6 + noise(x * 2.3 + 17) * 0.28 + noise(x * 5.1 + 41) * 0.12 }
  static func hash(_ i: CGFloat) -> CGFloat { let s = sin(i * 127.1 + 311.7) * 43758.5453; return s - floor(s) }
}
func mix(_ a: CGFloat, _ b: CGFloat, _ k: CGFloat) -> CGFloat { a + (b - a) * k }
func clamp(_ x: CGFloat, _ a: CGFloat = 0, _ b: CGFloat = 1) -> CGFloat { min(b, max(a, x)) }
func sstep(_ a: CGFloat, _ b: CGFloat, _ x: CGFloat) -> CGFloat { let t = clamp((x - a) / (b - a)); return t * t * (3 - 2 * t) }

/// Canvas-like path building.
final class P {
  let p = CGMutablePath()
  @discardableResult func m(_ x: CGFloat, _ y: CGFloat) -> P { p.move(to: CGPoint(x: x, y: y)); return self }
  @discardableResult func l(_ x: CGFloat, _ y: CGFloat) -> P { if p.isEmpty { m(x, y) } else { p.addLine(to: CGPoint(x: x, y: y)) }; return self }
  @discardableResult func q(_ cx: CGFloat, _ cy: CGFloat, _ x: CGFloat, _ y: CGFloat) -> P { p.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: cx, y: cy)); return self }
  @discardableResult func b(_ c1x: CGFloat, _ c1y: CGFloat, _ c2x: CGFloat, _ c2y: CGFloat, _ x: CGFloat, _ y: CGFloat) -> P {
    p.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: c1x, y: c1y), control2: CGPoint(x: c2x, y: c2y)); return self
  }
  /// Canvas `arc`: `ccw` = anticlockwise on screen (y-down).
  @discardableResult func arc(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ a0: CGFloat, _ a1: CGFloat, ccw: Bool = false) -> P {
    if abs(a1 - a0) >= 2 * .pi { p.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }
    else { p.addArc(center: CGPoint(x: x, y: y), radius: r, startAngle: a0, endAngle: a1, clockwise: ccw) }
    return self
  }
  @discardableResult func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> P { p.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)); return self }
  @discardableResult func ellipse(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ rot: CGFloat = 0) -> P {
    let t = CGAffineTransform(translationX: x, y: y).rotated(by: rot)
    p.addEllipse(in: CGRect(x: -rx, y: -ry, width: 2 * rx, height: 2 * ry), transform: t); return self
  }
  @discardableResult func rrect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> P {
    let r = max(0, min(r, w / 2, h / 2))
    p.addRoundedRect(in: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r); return self
  }
  @discardableResult func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> P { p.addRect(CGRect(x: x, y: y, width: w, height: h)); return self }
  @discardableResult func close() -> P { p.closeSubpath(); return self }
}

/// A painted picture: its size and anchor in points, drawn at `scale` pixels per point.
struct Sprite {
  let image: CGImage
  let size: CGSize
  let anchor: CGPoint
  var ext: CGFloat { max(hypot(anchor.x, anchor.y), hypot(size.width - anchor.x, anchor.y), hypot(anchor.x, size.height - anchor.y), hypot(size.width - anchor.x, size.height - anchor.y)) }
}

final class Pen {
  let g: CGContext
  let scale: CGFloat
  /// Like canvas `filter = blur(pt)`: while > 0, fills and strokes draw only their soft shadow.
  var blur: CGFloat = 0

  /// Layer pictures paint straight into an IOSurface: Core Animation shows it as it is, with no second copy of the
  /// pixels (a CGImage as layer contents is copied once more for the render server).
  let surface: IOSurface?

  /// A transparent bitmap `w` × `h` pt; user space is y-down points with `origin` at the top-left.
  init(_ w: CGFloat, _ h: CGFloat, scale: CGFloat, origin: CGPoint = .zero, surface: Bool = false) {
    self.scale = scale
    let pw = max(1, Int((w * scale).rounded(.up))), ph = max(1, Int((h * scale).rounded(.up)))
    let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue   // BGRA, Core Animation's own layout
    let sf = surface ? IOSurface(properties: [.width: pw, .height: ph, .bytesPerElement: 4, .pixelFormat: 0x42475241 /* 'BGRA' */]) : nil
    sf?.lock(options: [], seed: nil)
    self.surface = sf
    g = CGContext(data: sf?.baseAddress, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: sf?.bytesPerRow ?? 0, space: sRGB, bitmapInfo: info)!
    if let sf { g.clear(CGRect(x: 0, y: 0, width: pw, height: sf.height)) }
    g.translateBy(x: 0, y: CGFloat(ph)); g.scaleBy(x: scale, y: -scale); g.translateBy(x: -origin.x, y: -origin.y)
    g.interpolationQuality = .high
  }
  var image: CGImage { g.makeImage()! }
  /// The finished surface (layer contents); painting is over.
  var finished: IOSurface? { g.flush(); surface?.unlock(options: [], seed: nil); return surface }

  func save() { g.saveGState() }
  func restore() { g.restoreGState() }
  func translate(_ x: CGFloat, _ y: CGFloat) { g.translateBy(x: x, y: y) }
  func rotate(_ a: CGFloat) { g.rotate(by: a) }
  func scale(_ x: CGFloat, _ y: CGFloat) { g.scaleBy(x: x, y: y) }
  func alpha(_ a: CGFloat) { g.setAlpha(a) }
  func blend(_ m: CGBlendMode) { g.setBlendMode(m) }
  func clip(_ p: P, evenOdd: Bool = false) { g.addPath(p.p); g.clip(using: evenOdd ? .evenOdd : .winding) }

  func fill(_ p: P, _ ink: Ink) {
    if blur > 0, case .color(let c) = ink { soft(c) { g.addPath(p.p); g.fillPath() }; return }
    switch ink {
    case .color(let c): g.addPath(p.p); g.setFillColor(c); g.fillPath()
    default: save(); clip(p); gradient(ink); restore()
    }
  }
  func fill(_ p: P, _ c: CGColor) { fill(p, .color(c)) }

  func stroke(_ p: P, _ ink: Ink, _ w: CGFloat, cap: CGLineCap = .butt, join: CGLineJoin = .miter, dash: [CGFloat] = []) {
    g.setLineWidth(w); g.setLineCap(cap); g.setLineJoin(join); g.setLineDash(phase: 0, lengths: dash)
    if case .color(let c) = ink {
      if blur > 0 { soft(c) { g.addPath(p.p); g.strokePath() } } else { g.addPath(p.p); g.setStrokeColor(c); g.strokePath() }
    } else {
      save(); g.addPath(p.p); g.replacePathWithStrokedPath(); g.clip(); gradient(ink); restore()
    }
    g.setLineDash(phase: 0, lengths: [])
  }
  func stroke(_ p: P, _ c: CGColor, _ w: CGFloat, cap: CGLineCap = .butt, join: CGLineJoin = .miter, dash: [CGFloat] = []) {
    stroke(p, .color(c), w, cap: cap, join: join, dash: dash)
  }

  /// Fills the whole clip with a gradient.
  func gradient(_ ink: Ink) {
    let opts: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    switch ink {
    case .color(let c): g.setFillColor(c); g.fill(CGRect(x: -1e5, y: -1e5, width: 2e5, height: 2e5))
    case .linear(let a, let b, let s): g.drawLinearGradient(Self.grad(s), start: a, end: b, options: opts)
    case .radial(let c0, let r0, let c1, let r1, let s): g.drawRadialGradient(Self.grad(s), startCenter: c0, startRadius: r0, endCenter: c1, endRadius: r1, options: opts)
    }
  }
  static func grad(_ s: Stops) -> CGGradient {
    CGGradient(colorsSpace: sRGB, colors: s.map(\.1) as CFArray, locations: s.map(\.0))!
  }

  /// Draws `body`'s shapes far off the bitmap and keeps only their blurred shadow, here, in `color`.
  private func soft(_ color: CGColor, _ body: () -> Void) {
    let m = g.ctm, off: CGFloat = 20_000
    let d = CGPoint(x: off, y: 0).applying(CGAffineTransform(a: m.a, b: m.b, c: m.c, d: m.d, tx: 0, ty: 0).inverted())
    save()
    g.setShadow(offset: CGSize(width: -off, height: 0), blur: 2 * blur * scale, color: color)
    g.setFillColor(gray: 0, alpha: 1); g.setStrokeColor(gray: 0, alpha: 1)
    g.translateBy(x: d.x, y: d.y)
    body()
    restore()
  }

  /// A sprite with its anchor at (x, y).
  func put(_ s: Sprite, _ x: CGFloat, _ y: CGFloat, rot: CGFloat = 0, sc: CGFloat = 1, a: CGFloat = 1, flip: Bool = false) {
    guard a > 0.003 else { return }
    save(); translate(x, y); if flip { scale(-1, 1) }; if rot != 0 { rotate(rot) }; if sc != 1 { scale(sc, sc) }
    if a < 1 { g.setAlpha(a) }
    image(s.image, CGRect(x: -s.anchor.x, y: -s.anchor.y, width: s.size.width, height: s.size.height))
    restore()
  }
  /// `put` with a soft contact shadow under it (the design's putS).
  func putS(_ s: Sprite, _ x: CGFloat, _ y: CGFloat, rot: CGFloat = 0, sc: CGFloat = 1, a: CGFloat = 1, sh: CGFloat = 2) {
    save(); g.setShadow(offset: CGSize(width: 0, height: -0.7 * scale), blur: 2 * sh * scale * 0.5, color: rgba(0, 0, 0, 0.55))
    put(s, x, y, rot: rot, sc: sc, a: a); restore()
  }
  /// An image upright in a y-down rect.
  func image(_ img: CGImage, _ r: CGRect) {
    save(); translate(r.minX, r.maxY); scale(1, -1); g.draw(img, in: CGRect(x: 0, y: 0, width: r.width, height: r.height)); restore()
  }

  /// The design's radial glow sprite, stretched to `w` × `h` around (x, y).
  func glow(_ c: RGB, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ a: CGFloat) {
    guard a > 0.003, w > 0, h > 0 else { return }
    save(); g.setAlpha(min(1, a)); translate(x, y); scale(w / 2, h / 2)
    g.drawRadialGradient(Self.grad([(0, rgba(c, 1)), (0.18, rgba(c, 0.62)), (0.42, rgba(c, 0.26)), (0.7, rgba(c, 0.08)), (1, rgba(c, 0))]),
                         startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [])
    restore()
  }
  /// A soft snowflake dot (the design's flake sprite).
  func flake(_ c: RGB, _ x: CGFloat, _ y: CGFloat, _ d: CGFloat, _ a: CGFloat) {
    guard a > 0.003 else { return }
    save(); g.setAlpha(min(1, a)); translate(x, y); scale(d / 2, d / 2)
    g.drawRadialGradient(Self.grad([(0, rgba(c, 1)), (0.22, rgba(c, 0.85)), (0.5, rgba(c, 0.22)), (1, rgba(c, 0))]),
                         startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [])
    restore()
  }
  /// A four-point glint at strength `k` (0…1).
  func glint(_ x: CGFloat, _ y: CGFloat, _ k: CGFloat, _ L: CGFloat = 6, _ c: RGB = (255, 250, 236)) {
    let e = pow(sin(.pi * clamp(k)), 2); guard e > 0.01 else { return }
    save(); blend(.plusLighter)
    glow(Art.white, x, y, 10 * e, 10 * e, 0.8 * e)
    for (dx, dy, l) in [(1.0, 0.0, L * e), (0.0, 1.0, L * e * 0.7)] as [(CGFloat, CGFloat, CGFloat)] {
      stroke(P().m(x - dx * l, y - dy * l).l(x + dx * l, y + dy * l),
             lin(x - dx * l, y - dy * l, x + dx * l, y + dy * l, [(0, rgba(c, 0)), (0.5, rgba(c, 0.95 * e)), (1, rgba(c, 0))]), 0.6)
    }
    restore()
  }
}

/// Paints a sprite `w` × `h` pt at `scale` (the design's `art()`).
func paint(_ w: CGFloat, _ h: CGFloat, scale: CGFloat, ax: CGFloat? = nil, ay: CGFloat? = nil, _ body: (Pen) -> Void) -> Sprite {
  let pen = Pen(w, h, scale: scale); body(pen)
  return Sprite(image: pen.image, size: CGSize(width: w, height: h), anchor: CGPoint(x: ax ?? w / 2, y: ay ?? h / 2))
}
