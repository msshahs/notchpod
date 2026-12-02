import CoreGraphics
import Foundation

// The Christmas pieces, painted in code (gradients, highlights, soft shadows): baubles, bulbs, holly, snow, garland,
// hat, sleigh, snowman, elf, knit, gingerbread, train. Built once per look at the screen's scale and kept while
// the look is on. All original art; no named characters.

/// A long strip bent along the island's lower edge; `top` is how far its body starts below the strip's top.
struct Strip { let sprite: Sprite; let top: CGFloat }

final class Art {
  static let stripLength: CGFloat = 760
  static let white: RGB = (255, 248, 236)
  static let col: [String: RGB] = ["red": (255, 64, 58), "green": (70, 225, 120), "gold": (255, 186, 70), "blue": (90, 150, 255),
                                   "warm": (255, 170, 80), "white": (255, 248, 236), "candle": (255, 214, 160), "cool": (214, 228, 248)]
  static let goldMetal = hexStops([(0, "#4f340c"), (0.18, "#c99a45"), (0.36, "#fff1c8"), (0.55, "#b8872f"), (0.8, "#f2d58e"), (1, "#4a300a")])
  static let redRib = hexStops([(0, "#7a0818"), (0.5, "#ff5a64"), (1, "#7a0818")])
  static let greenRib = hexStops([(0, "#0b3a1e"), (0.5, "#5fd08a"), (1, "#0b3a1e")])

  /// Pixels per point for small sprites (drawn a little larger than the screen so scaled pieces stay sharp).
  let s: CGFloat
  /// Pixels per point for the long strips.
  let ss: CGFloat
  init(scale: CGFloat) { s = scale * 1.25; ss = scale }   // 1.25: sharp when scaled up a little, 30 % less memory than 1.5

  private var cache: [String: Any] = [:]
  func purge() { cache = [:] }
  func once<T>(_ key: String, _ make: () -> T) -> T {
    if let v = cache[key] as? T { return v }
    let v = make(); cache[key] = v; return v
  }

  // MARK: Shared painting helpers

  static func leaf(_ g: Pen, _ x: CGFloat, _ y: CGFloat, _ len: CGFloat, _ wid: CGFloat, _ ang: CGFloat, _ light: String = "#3a8a4c") {
    g.save(); g.translate(x, y); g.rotate(ang)
    let sp: [CGFloat] = [0.2, 0.44, 0.68, 0.88]
    func hw(_ u: CGFloat) -> CGFloat { wid * pow(sin(.pi * clamp(u)), 0.7) }
    let p = P().m(0, 0); var pu: CGFloat = 0
    for u in sp { let m = (pu + u) / 2; p.q(m * len, -hw(m) * 0.5, u * len, -hw(u) * 1.12); pu = u }
    p.q(0.97 * len, -hw(0.95) * 0.3, len, 0); pu = 1
    for u in sp.reversed() { let m = (pu + u) / 2; p.q(m * len, hw(m) * 0.5, u * len, hw(u) * 1.12); pu = u }
    p.q(0.06 * len, hw(0.08) * 0.4, 0, 0)
    g.fill(p, lin(0, -wid, 0, wid, [(0, hex(light)), (0.5, hex("#1b5a2e")), (1, hex("#0a2c16"))]))
    g.save(); g.clip(p); g.blur = wid * 0.25; g.fill(P().ellipse(len * 0.45, -wid * 0.4, len * 0.3, wid * 0.25), rgba(255, 255, 255, 0.28)); g.blur = 0; g.restore()
    g.stroke(P().m(0, 0).q(len * 0.5, -wid * 0.08, len * 0.96, 0), rgba(150, 210, 140, 0.55), wid * 0.09)
    g.restore()
  }
  static func berry(_ g: Pen, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
    g.fill(P().circle(x, y, r), rad(x - r * 0.35, y - r * 0.35, r * 0.05, x, y, r, hexStops([(0, "#ff7a6e"), (0.35, "#d8141f"), (1, "#55000a")])))
    g.fill(P().circle(x - r * 0.38, y - r * 0.4, r * 0.2), rgba(255, 255, 255, 0.9))
  }
  static func fluff(_ g: Pen, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ hi: String = "#ffffff", _ lo: String = "#aab8cc") {
    g.fill(P().circle(x, y, r), rad(x - r * 0.3, y - r * 0.45, r * 0.05, x, y, r * 1.08, hexStops([(0, hi), (0.5, "#eef3fb"), (0.82, "#c9d5e8"), (1, lo)])))
  }
  static func eyeDot(_ g: Pen, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
    g.fill(P().ellipse(x, y, r * 0.86, r), rad(x - r * 0.3, y - r * 0.35, r * 0.1, x, y, r * 1.05, hexStops([(0, "#5a4640"), (0.6, "#1a1210"), (1, "#050302")])))
    g.fill(P().circle(x - r * 0.28, y - r * 0.38, r * 0.34), rgba(255, 255, 255, 1))
    g.fill(P().circle(x + r * 0.3, y + r * 0.35, r * 0.14), rgba(255, 255, 255, 0.7))
  }
  static func blush(_ g: Pen, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
    g.blur = r * 0.45; g.fill(P().ellipse(x, y, r, r * 0.62), rgba(255, 105, 120, 0.55)); g.blur = 0
  }
  static func sheen(_ g: Pen, _ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ a: CGFloat = 0.45, _ rot: CGFloat = 0) {
    g.blur = min(rx, ry) * 0.6; g.fill(P().ellipse(x, y, rx, ry, rot), rgba(255, 255, 255, a)); g.blur = 0
  }
  static func giftBox(_ g: Pen, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ body: [String], _ rib: Stops, _ bow: String) {
    g.fill(P().rrect(x, y, w, h, min(w, h) * 0.1), lin(x, 0, x + w, 0, hexStops([(0, body[0]), (0.55, body[1]), (1, body[2])])))
    g.fill(P().rect(x, y, w, h * 0.3), lin(0, y, 0, y + h * 0.32, [(0, rgba(255, 255, 255, 0.35)), (1, rgba(255, 255, 255, 0))]))
    g.fill(P().rect(x, y + h * 0.27, w, h * 0.06), rgba(0, 0, 0, 0.25))
    g.fill(P().rect(x + w * 0.41, y, w * 0.18, h), lin(x + w * 0.4, 0, x + w * 0.6, 0, rib))
    for sg: CGFloat in [-1, 1] { g.fill(P().ellipse(x + w / 2 + sg * w * 0.17, y - h * 0.06, w * 0.17, h * 0.12, sg * 0.5), hex(bow)) }
    g.fill(P().circle(x + w / 2 - w * 0.2, y - h * 0.1, w * 0.05), rgba(255, 255, 255, 0.4))
  }
  /// Fills many small dots in a few alpha steps (the design paints each one; a few batches look the same).
  static func dots(_ g: Pen, _ list: [(x: CGFloat, y: CGFloat, r: CGFloat, a: CGFloat)], _ c: RGB) {
    var buckets: [Int: P] = [:]
    for d in list { let k = Int((d.a * 10).rounded()); (buckets[k] ?? { let p = P(); buckets[k] = p; return p }()).circle(d.x, d.y, d.r) }
    for (k, p) in buckets { g.fill(p, rgba(c, CGFloat(k) / 10)) }
  }

  // MARK: Ornaments

  func bauble(_ c: [String], _ rim: CGColor, _ r: CGFloat) -> Sprite {
    once("bauble\(c[1])\(r)") {
      let W = r * 2 + 3, cx = W / 2, cy = r * 1.55 + 1.5, top = cy - r - r * 0.3
      return paint(W, cy + r + 1.5, scale: s, ax: cx, ay: top - r * 0.2) { g in
        let ball = P().circle(cx, cy, r)
        g.fill(ball, rad(cx - r * 0.36, cy - r * 0.42, r * 0.05, cx + r * 0.08, cy + r * 0.1, r * 1.1, hexStops([(0, c[0]), (0.3, c[1]), (0.74, c[2]), (1, c[3])])))
        g.save(); g.clip(ball)
        g.fill(P().rect(0, 0, W, cy + r), lin(0, cy - r * 0.05, 0, cy + r * 0.45, [(0, rgba(0, 0, 0, 0)), (0.5, rgba(0, 0, 0, 0.2)), (1, rgba(0, 0, 0, 0))]))
        g.blend(.plusLighter)
        g.blur = r * 0.16; g.stroke(P().arc(cx, cy, r * 0.93, .pi * 0.02, .pi * 0.78), rim, r * 0.22)
        for (u, v, k) in [(-0.35, 0.55, "red"), (-0.05, 0.66, "gold"), (0.25, 0.58, "green"), (0.48, 0.4, "blue")] as [(CGFloat, CGFloat, String)] {
          g.blur = r * 0.05; g.fill(P().circle(cx + u * r, cy + v * r, r * 0.06), rgba(Art.col[k]!, 0.55))
        }
        g.blend(.normal)
        g.blur = r * 0.3; g.fill(P().ellipse(cx - r * 0.3, cy - r * 0.36, r * 0.5, r * 0.34, -0.7), rgba(255, 255, 255, 0.32))
        g.blur = r * 0.05; g.fill(P().ellipse(cx - r * 0.4, cy - r * 0.46, r * 0.24, r * 0.13, -0.75), rgba(255, 255, 255, 0.9))
        g.fill(P().circle(cx + r * 0.4, cy - r * 0.58, r * 0.055), rgba(255, 255, 255, 0.8))
        g.blur = r * 0.12; g.fill(P().ellipse(cx, cy - r * 0.98, r * 0.36, r * 0.14), rgba(0, 0, 0, 0.45)); g.blur = 0
        g.restore()
        let cw = r * 0.6, ch = r * 0.36, ct = cy - r - ch * 0.45
        g.fill(P().rrect(cx - cw / 2, ct, cw, ch, r * 0.06), lin(cx - cw / 2, 0, cx + cw / 2, 0, Art.goldMetal))
        let ribs = P(); for i in 1..<5 { let x = cx - cw / 2 + cw * CGFloat(i) / 5; ribs.m(x, ct + ch * 0.15).l(x, ct + ch) }
        g.stroke(ribs, rgba(70, 40, 5, 0.5), r * 0.03)
        g.stroke(P().arc(cx, ct - r * 0.05, r * 0.14, .pi, 0), hex("#d9b25e"), r * 0.07)
      }
    }
  }
  static let redGlass = ["#ff8a80", "#d8121f", "#7a0410", "#2a0005"], redRim = rgba(255, 170, 90, 0.9)

  func bulb(_ k: String) -> Sprite {
    once("bulb\(k)") {
      let light: [String: (String, String)] = ["red": ("#ff9a8a", "#6a0508"), "green": ("#a8ffc0", "#063a18"), "gold": ("#ffe2a0", "#7a4206"), "blue": ("#bcd6ff", "#0a2266")]
      let (hi, deep) = light[k]!, rgb = Art.col[k]!
      return paint(8, 14.2, scale: s, ax: 4, ay: 0.4) { g in
        let cx: CGFloat = 4
        let p = P().m(cx - 1.5, 3.2).b(cx - 1.6, 5, cx - 3.6, 6.2, cx - 3.6, 8.8).b(cx - 3.6, 11.6, cx - 1.4, 13.4, cx, 13.7)
          .b(cx + 1.4, 13.4, cx + 3.6, 11.6, cx + 3.6, 8.8).b(cx + 3.6, 6.2, cx + 1.6, 5, cx + 1.5, 3.2).close()
        g.fill(p, rad(cx - 0.2, 9.2, 0.2, cx, 9, 5, [(0, hex("#fffbea")), (0.26, hex(hi)), (0.66, rgba(rgb, 1)), (1, hex(deep))]))
        g.save(); g.clip(p)
        let lines = P(); for dx: CGFloat in [-2.3, -0.8, 0.8, 2.3] { lines.m(cx + dx * 0.45, 3.4).q(cx + dx * 1.3, 9, cx + dx * 0.15, 13.7) }
        g.stroke(lines, rgba(255, 255, 255, 0.2), 0.22)
        g.blur = 0.25; g.fill(P().ellipse(cx - 1.9, 7.8, 0.5, 1.8, 0.2), rgba(255, 255, 255, 0.75)); g.blur = 0
        g.restore()
        g.fill(P().rrect(cx - 1.9, 0, 3.8, 3.9, 0.7), lin(cx - 1.9, 0, cx + 1.9, 0, hexStops([(0, "#06170c"), (0.4, "#2f6a40"), (0.6, "#1a4528"), (1, "#04110a")])))
        g.fill(P().rect(cx - 1.9, 3.3, 3.8, 0.6), rgba(0, 0, 0, 0.4))
      }
    }
  }

  var holly: Sprite {
    once("holly") {
      paint(26, 16, scale: s, ax: 13, ay: 6) { g in
        Art.leaf(g, 12, 7, 12, 3.6, .pi + 0.35); Art.leaf(g, 13, 7, 12.5, 3.6, -0.25, "#45995a"); Art.leaf(g, 13, 8, 8, 2.6, 1.2, "#2f7a42")
        Art.berry(g, 11.4, 8.6, 2.1); Art.berry(g, 14.4, 8.2, 2); Art.berry(g, 12.8, 5.9, 1.9)
      }
    }
  }

  var bow: Sprite {
    once("bow") {
      paint(32, 26, scale: s, ax: 16, ay: 5) { g in
        func loop(_ sx: CGFloat) {
          g.save(); g.translate(16, 7); g.scale(sx, 1)
          let p = P().m(0, 0).b(-4, -8.5, -14.5, -8, -13.5, -1).b(-12.5, 5, -5, 5, 0, 0)
          g.fill(p, rad(-7, -2, 0.5, -7, -1, 9, hexStops([(0, "#f04a58"), (0.45, "#b5122a"), (1, "#4e0310")])))
          g.save(); g.clip(p); g.blur = 1.2; g.fill(P().ellipse(-8, -1, 3.3, 2, -0.2), rgba(40, 0, 6, 0.6)); g.blur = 0; g.restore()
          g.stroke(p, hex("#e9c77b"), 0.45); g.restore()
        }
        func tail(_ sx: CGFloat, _ len: CGFloat) {
          g.save(); g.translate(16, 8); g.scale(sx, 1)
          let p = P().m(-1.5, 0).l(-6, len).l(-4.6, len - 1.6).l(-3, len + 0.6).l(1.5, 1).close()
          g.fill(p, lin(-6, 0, 2, 0, hexStops([(0, "#6a0614"), (0.5, "#d42438"), (1, "#7a0818")]))); g.stroke(p, hex("#e9c77b"), 0.4); g.restore()
        }
        tail(1, 16); tail(-1, 14); loop(1); loop(-1)
        let knot = P().rrect(13.3, 3.4, 5.4, 7.4, 2)
        g.fill(knot, lin(13.2, 0, 18.8, 0, hexStops([(0, "#7a0818"), (0.45, "#ef4656"), (1, "#6a0614")]))); g.stroke(knot, hex("#e9c77b"), 0.45)
      }
    }
  }

  func star(_ r: CGFloat, _ light: String, _ dark: String) -> Sprite {
    once("star\(r)") {
      paint(r * 2 + 2, r * 2 + 2, scale: s) { g in
        let c = r + 1
        for i in 0..<5 {
          let a = -CGFloat.pi / 2 + CGFloat(i) * .pi * 2 / 5
          for sgn: CGFloat in [-1, 1] {
            let b = a + sgn * .pi / 5
            g.fill(P().m(c, c).l(c + cos(a) * r, c + sin(a) * r).l(c + cos(b) * r * 0.42, c + sin(b) * r * 0.42).close(),
                   hex((sgn < 0) == (sin(a) < 0.3) ? light : dark))
          }
        }
      }
    }
  }

  var crystal: Sprite {
    once("crystal") {
      paint(16, 16, scale: s) { g in
        g.translate(8, 8)
        for i in 0..<6 {
          g.save(); g.rotate(CGFloat(i) * .pi / 3)
          g.stroke(P().m(0, 0).l(0, -6.6), rgba(240, 246, 255, 0.95), 0.9, cap: .round)
          let v = P(); for (y, l) in [(-2.8, 1.8), (-4.6, 1.4)] as [(CGFloat, CGFloat)] { v.m(-l, y - l).l(0, y).l(l, y - l) }
          g.stroke(v, rgba(240, 246, 255, 0.95), 0.7, cap: .round)
          g.restore()
        }
        g.fill(P().circle(0, 0, 1.1), hex("#ffffff"))
      }
    }
  }

  /// A soft flake for the falling snow (the burst-only emitter).
  func flake(_ c: RGB) -> Sprite { once("flake\(c.0)") { paint(8, 8, scale: s) { $0.flake(c, 4, 4, 8, 1) } } }

  var puff: Sprite {
    once("puff") {
      paint(16, 10, scale: s, ax: 8, ay: 3.2) { g in
        Rand.seed = 12
        let b: [(CGFloat, CGFloat, CGFloat)] = [(8, 5.2, 3.1), (4.6, 5.8, 2.4), (11.4, 5.9, 2.5), (6.4, 3.6, 2.1), (10, 3.7, 2.2), (2.6, 6.6, 1.5), (13.4, 6.7, 1.5)]
        let sh = P(); for (x, y, r) in b { sh.circle(x, y + 0.9, r) }
        g.blur = 0.8; g.fill(sh, rgba(20, 35, 70, 0.4)); g.blur = 0
        for (x, y, r) in b { Art.fluff(g, x, y, r) }
        Art.dots(g, (0..<24).map { _ in (2 + Rand.next() * 12, 2 + Rand.next() * 6, 0.1 + Rand.next() * 0.12, 0.9) }, (255, 255, 255))
      }
    }
  }

  var cane: Sprite {
    once("cane") {
      paint(15, 36, scale: s, ax: 6.5, ay: 7) { g in
        let p = P().m(10.5, 34).l(10.5, 9).arc(6.5, 9, 4, 0, .pi, ccw: true).l(2.5, 12)
        g.save()
        g.g.addPath(p.p); g.g.setLineWidth(3.4); g.g.setLineCap(.round); g.g.replacePathWithStrokedPath(); g.g.clip()
        g.fill(P().rect(0, 0, 15, 36), hex("#f4f1ec"))
        g.save(); g.rotate(-0.6); let st = P(); var y: CGFloat = -20; while y < 50 { st.rect(-20, y, 60, 1.5); y += 3.4 }; g.fill(st, hex("#d3142a")); g.restore()
        g.fill(P().rect(0, 9, 15, 27), lin(8.8, 0, 12.2, 0, [(0, rgba(255, 255, 255, 0.55)), (0.35, rgba(255, 255, 255, 0)), (1, rgba(60, 0, 10, 0.35))]))
        g.fill(P().rect(0, 0, 15, 9.5), rad(5.5, 7, 0.5, 6.5, 9, 5.8, [(0, rgba(255, 255, 255, 0)), (0.6, rgba(255, 255, 255, 0)), (0.75, rgba(255, 255, 255, 0.4)), (1, rgba(60, 0, 10, 0.35))]))
        g.restore()
      }
    }
  }

  // MARK: Strips (bent along the lower edge)
  // No dark under-band beneath a strip: it read as the island being taller than its shape (pop-ups over the menu bar).

  func snow(_ sd: Int, big: Bool) -> Strip {
    once("snow\(sd)") {
      let L = Art.stripLength, top: CGFloat = 3.5
      let sp = paint(L, 24, scale: ss, ax: 0, ay: 0) { g in
        Rand.seed = sd
        let body = P().rect(-6, 0, L + 12, top + 2.5)
        var lumps: [(CGFloat, CGFloat, CGFloat)] = []
        var x: CGFloat = -6
        while x < L + 6 {
          let n = Rand.fbm(x * 0.045 + CGFloat(sd)), mound = max(0, Rand.noise(x * 0.013 + CGFloat(sd) * 3) - 0.5) * 2
          let r = (big ? 4.4 : 3.4) * (0.72 + 0.55 * n) * (1 + 0.45 * mound), y = top + (big ? 2.4 : 1.6) + n * 2.4 + mound * 1.5
          lumps.append((x, y, r)); body.circle(x, y, r)
          if Rand.next() < 0.1 { let dr = 1 + Rand.next() * 0.5, dl = 1.1 + Rand.next() * 1.2; body.ellipse(x, y + r - 0.4 + dl / 2, dr, dl) }
          x += r * (0.85 + Rand.next() * 0.5)
        }
        g.fill(body, lin(0, 0, 0, top + (big ? 15 : 13), hexStops([(0, "#b8c8de"), (0.22, "#f8fbff"), (0.55, "#e9f0f9"), (0.82, "#bccce2"), (1, "#8ea4c4")])))
        g.save(); g.clip(body)
        let hi = P(), crease = P()
        for (i, (x, y, r)) in lumps.enumerated() {
          hi.ellipse(x - r * 0.12, y - r * 0.32, r * 0.62, r * 0.42)
          if i > 0 { crease.ellipse(x - r * 0.9, y + r * 0.55, r * 0.35, r * 0.5) }
        }
        g.blur = 0.9; g.fill(hi, rgba(255, 255, 255, 0.7)); g.blur = 0.8; g.fill(crease, rgba(80, 105, 150, 0.28)); g.blur = 0
        Art.dots(g, (0..<Int(L * 1.2)).map { _ in let a = 0.55 + Rand.next() * 0.45; return (Rand.next() * L, top - 1 + Rand.next() * 9, 0.12 + Rand.next() * 0.2, a) }, (255, 255, 255))
        g.restore()
      }
      return Strip(sprite: sp, top: top)
    }
  }

  func garland(_ sd: Int, k: CGFloat) -> Strip {
    once("garland\(sd)\(k)") {
      let L = Art.stripLength, mid = 10 * k
      let sp = paint(L, 28, scale: ss, ax: 0, ay: 0) { g in
        Rand.seed = sd
        g.blur = 1.2; g.fill(P().rrect(-5, mid - 4.5 * k, L + 10, 9 * k, 4.5 * k), rgba(3, 14, 8, 0.95)); g.blur = 0
        for (c1, c2, len) in [("#0b2716", "#163f25", 5.4 * k), ("#15452a", "#2a6b40", 4.6 * k), ("#226238", "#4f9a5c", 3.8 * k)] {
          let a1 = P(), a2 = P(); var x: CGFloat = -6
          while x < L + 6 {
            let bx = x + (Rand.next() - 0.5), by = mid + (Rand.next() - 0.5) * 6 * k, a = .pi / 2 + (Rand.next() - 0.5) * .pi * 1.7, l = len * (0.7 + Rand.next() * 0.8)
            let ex = bx + cos(a) * l, ey = by + sin(a) * l * 0.85
            a1.m(bx, by).l(ex, ey); a2.m(mix(bx, ex, 0.5), mix(by, ey, 0.5)).l(ex, ey)
            x += 0.55
          }
          g.stroke(a1, hex(c1), 0.42, cap: .round); g.stroke(a2, hex(c2), 0.36, cap: .round)
        }
        Art.dots(g, (0..<Int(L / 2.2)).map { _ in
          let x = Rand.next() * L, y = mid - 3 * k + Rand.next() * 5 * k, a = 0.35 + Rand.next() * 0.45; return (x, y, 0.25 + Rand.next() * 0.35, a)
        }, (235, 242, 255))
        var x: CGFloat = 30
        while x < L {
          let y = mid + (2.5 + Rand.next() * 2) * k
          if k >= 1 {
            g.fill(P().ellipse(x, y, 1.7, 2.8, 0.3), rad(x - 0.8, y - 1, 0.2, x, y, 3, hexStops([(0, "#a0683a"), (0.6, "#5a3418"), (1, "#24130a")])))
            let sc = P(); for j in -1..<3 { let jy = y + CGFloat(j) * 1.1; sc.m(x - 1.5, jy - 0.6).q(x, jy + 0.4, x + 1.5, jy - 0.6) }
            g.stroke(sc, rgba(20, 8, 2, 0.6), 0.25)
          }
          x += 70 + Rand.next() * 60
        }
      }
      return Strip(sprite: sp, top: (10 - 4.2) * k)
    }
  }

  /// "dust": a delicate line of snow; "drips": a thin cap with drips and clear icicles.
  func thinSnow(drips: Bool) -> Strip {
    once("thin\(drips)") {
      let L = Art.stripLength, top: CGFloat = 1.6, sd = drips ? 93 : 91
      let sp = paint(L, 16, scale: ss, ax: 0, ay: 0) { g in
        Rand.seed = sd
        let white = hex("#ffffff"), shape = P().rect(-6, 0, L + 12, top + 1.1)
        var lumps: [(CGFloat, CGFloat, CGFloat)] = [], ice: [(CGFloat, CGFloat, CGFloat)] = []
        var x: CGFloat = -6
        while x < L + 6 {
          let n = Rand.fbm(x * 0.06 + CGFloat(sd)), mound = max(0, Rand.noise(x * 0.02 + CGFloat(sd) * 3) - 0.55) * 2.2
          let r = (drips ? 1.55 : 1.4) * (0.6 + 0.8 * n) * (1 + 0.4 * mound), y = top + 0.2 + n * 1.2 + mound * 0.9
          lumps.append((x, y, r)); shape.circle(x, y, r)
          x += r * (1 + Rand.next() * 0.5)
        }
        if drips {
          var x = 6 + Rand.next() * 8
          while x < L {
            if Rand.next() < 0.5 {
              let w = 1.25 + Rand.next() * 0.5, l = 1.2 + Rand.next() * 2.2, y0 = top + 1.4
              shape.m(x - w * 1.5, y0 - 0.4).q(x - w, y0, x - w * 0.9, y0 + l).arc(x, y0 + l, w * 0.9, .pi, 0, ccw: true).q(x + w, y0, x + w * 1.5, y0 - 0.4).close()
            } else { ice.append((x, 0.85 + Rand.next() * 0.4, 3.8 + Rand.next() * 3.4)) }
            x += 13 + Rand.next() * 17
          }
        }
        g.fill(shape, white)
        g.blend(.sourceAtop)
        g.fill(P().rect(-6, 0, L + 12, 16), lin(0, 0, 0, top + 7.5, hexStops([(0, "#c2d0e4"), (0.25, "#ffffff"), (0.6, "#eef4fb"), (1, "#c3d1e6")])))
        let hi = P(); for (x, y, r) in lumps { hi.ellipse(x - r * 0.15, y - r * 0.35, r * 0.55, r * 0.32) }
        g.blur = 0.35; g.fill(hi, rgba(255, 255, 255, 0.85)); g.blur = 0
        Art.dots(g, (0..<Int(L * 0.9)).map { _ in let a = 0.6 + Rand.next() * 0.4; return (Rand.next() * L, top + Rand.next() * 3, 0.1 + Rand.next() * 0.14, a) }, (255, 255, 255))
        g.blend(.normal)
        for (x, w, l) in ice {
          let y0 = top + 0.8, p = P().m(x - w, y0).q(x - w * 0.4, y0 + l * 0.6, x, y0 + l).q(x + w * 0.3, y0 + l * 0.55, x + w, y0).close()
          g.fill(p, lin(0, y0, 0, y0 + l, [(0, rgba(250, 252, 255, 1)), (0.5, rgba(205, 228, 250, 0.92)), (1, rgba(220, 240, 255, 0.6))]))
          g.stroke(P().m(x - w * 0.55, y0 + 0.3).q(x - w * 0.3, y0 + l * 0.5, x - 0.05, y0 + l * 0.9), rgba(255, 255, 255, 0.9), 0.18)
          g.fill(P().circle(x, y0 + l - 0.15, 0.2), white)
        }
      }
      return Strip(sprite: sp, top: top)
    }
  }

  static let knitColors: [Character: [String]] = ["r": ["#ff7070", "#d42a36", "#6e0a14"], "w": ["#ffffff", "#f1ebe0", "#b5a892"], "g": ["#6fd08a", "#1f7a3e", "#0a361a"]]
  static let motifs = [["..#..", "#.#.#", ".###.", "#.#.#", "..#.."], [".#.#.", "#####", "#####", ".###.", "..#.."], ["..#..", ".###.", "#####", "..#..", "..#.."]]
  var knit: Strip {
    once("knit") {
      let L = Art.stripLength, rows = 7, ch: CGFloat = 1.2, cw: CGFloat = 1.48
      let sp = paint(L, 12, scale: ss, ax: 0, ay: 0) { g in
        Rand.seed = 88
        func at(_ c: Int, _ r: Int) -> Character {
          if r == 0 || r == rows - 1 { return "g" }
          let m = c / 7, k = c % 7; if k > 4 { return "r" }
          return Array(Art.motifs[m % 3][r - 1])[k] == "#" ? "w" : "r"
        }
        // One pass per colour and shade: the same stitches as painting each one, far fewer draw calls.
        var base: [Character: P] = [:], st: [Character: [P]] = [:]
        for r in 0..<rows {
          for c in 0..<(Int((L / cw).rounded(.up)) + 2) {
            let k = at(c, r), x = -1 + CGFloat(c) * cw, y = CGFloat(r) * ch
            (base[k] ?? { let p = P(); base[k] = p; return p }()).rect(x, y, cw, ch)
            if st[k] == nil { st[k] = [P(), P()] }
            for (i, sg) in ([-1, 1] as [CGFloat]).enumerated() {
              st[k]![i].p.addEllipse(in: CGRect(x: -cw * 0.27, y: -ch * 0.64, width: cw * 0.54, height: ch * 1.28),
                                     transform: CGAffineTransform(translationX: x + cw / 2 + sg * cw * 0.22, y: y + ch * 0.52).rotated(by: sg * 0.55))
            }
          }
        }
        for (k, p) in base { g.fill(p, hex(Art.knitColors[k]![2])) }
        for (k, ps) in st {
          let c = Art.knitColors[k]!
          for p in ps { g.fill(p, hex(c[1])) }
          for p in ps { g.save(); g.clip(p); g.fill(P().rect(0, 0, L, CGFloat(rows) * ch), lin(0, 0, 0, ch * 0.5, [(0, hex(c[0], 0.6)), (1, hex(c[0], 0))])); g.restore() }
        }
        g.fill(P().rect(0, 0, L, CGFloat(rows) * ch), lin(0, 0, 0, CGFloat(rows) * ch, [(0, rgba(255, 255, 255, 0.12)), (0.5, rgba(0, 0, 0, 0)), (1, rgba(0, 0, 0, 0.28))]))
        let fuzz = P()
        for _ in 0..<Int(L * 1.4) { let x = Rand.next() * L, y = CGFloat(rows) * ch - 0.3 + Rand.next() * 0.6, a = .pi / 2 + (Rand.next() - 0.5) * 1.6; fuzz.m(x, y).l(x + cos(a) * 0.7, y + sin(a) * 0.7) }
        g.stroke(fuzz, rgba(255, 240, 235, 0.28), 0.1)
      }
      return Strip(sprite: sp, top: 1.6)
    }
  }

  var icing: Strip {
    once("icing") {
      let L = Art.stripLength, top: CGFloat = 1.6, Pd: CGFloat = 9.6
      let sp = paint(L, 13, scale: ss, ax: 0, ay: 0) { g in
        Rand.seed = 71
        let J = Array(stride(from: -Pd, to: L + Pd, by: Pd))
        let kept = J.filter { _ in Rand.next() < 0.22 }, drips = kept.map { ($0, 1.2 + Rand.next() * 2.4) }
        func shapes(_ dy: CGFloat, _ lw: CGFloat, _ c: CGColor, _ blur: CGFloat) {
          g.save(); g.translate(0, dy); g.blur = blur
          g.stroke(P().m(-6, top + 0.5).l(L + 6, top + 0.5), c, 2.3 * lw, cap: .round)
          let sw = P(); for x in J { sw.m(x, top + 1.5).q(x + Pd / 2, top + 7, x + Pd, top + 1.5) }
          g.stroke(sw, c, 1.8 * lw, cap: .round)
          let dots = P(); for x in J { dots.circle(x, top + 2.4, 1.45 * lw) }
          for (x, l) in drips { dots.ellipse(x, top + 2.8 + l / 2, 0.72 * lw, l / 2 + 0.4) }
          g.fill(dots, c)
          g.blur = 0; g.restore()
        }
        shapes(0, 1, hex("#efe8de"), 0)
        g.blend(.sourceAtop); shapes(0.55, 0.55, rgba(150, 120, 95, 0.6), 0.35); shapes(-0.42, 0.32, rgba(255, 255, 255, 0.98), 0.1)
      }
      return Strip(sprite: sp, top: top)
    }
  }

  // MARK: 3 · Playful

  var hat: Sprite {
    once("hat") {
      paint(46, 40, scale: s, ax: 40, ay: 1) { g in
        let p = P().m(40, 1).b(30, -2.5, 15, 1, 9.5, 14).q(6.5, 22, 6.5, 29).q(10.5, 22, 17, 22.5).b(26, 23, 33, 30, 40, 33.5).close()
        g.fill(p, rad(28, 7, 1, 26, 12, 30, hexStops([(0, "#ff5a62"), (0.35, "#d61a2c"), (0.75, "#8c0a18"), (1, "#4c040b")])))
        g.save(); g.clip(p); g.blur = 1.4
        g.stroke(P().m(39, 26).b(30, 20, 20, 16, 12, 19), rgba(60, 0, 8, 0.55), 2.2)
        g.stroke(P().m(39, 2.5).b(30, 0, 17, 3, 11, 14), rgba(255, 150, 150, 0.35), 2)
        g.blur = 0; g.restore()
        Rand.seed = 9
        let fur = P(); var puffs: [(CGFloat, CGFloat, CGFloat)] = []; var y: CGFloat = 35
        while y >= -2 { let x = 40 + (Rand.next() - 0.5) * 1.2, r = 3.5 + Rand.next() * 0.9; puffs.append((x, y, r)); fur.circle(x, y, r); y -= 2.2 }
        g.fill(fur, lin(35.5, 0, 44.5, 0, hexStops([(0, "#9fb0c8"), (0.3, "#f6f9ff"), (0.6, "#e4ebf6"), (1, "#9cadc6")])))
        g.save(); g.clip(fur)
        let hi = P(), lo = P(); for (x, y, r) in puffs { hi.ellipse(x - r * 0.25, y - r * 0.2, r * 0.45, r * 0.55); lo.ellipse(x + r * 0.3, y + r * 0.75, r * 0.5, r * 0.3) }
        g.blur = 0.8; g.fill(hi, rgba(255, 255, 255, 0.65)); g.fill(lo, rgba(90, 110, 150, 0.22)); g.blur = 0
        g.restore()
        Art.dots(g, (0..<40).map { _ in (37 + Rand.next() * 6, -1 + Rand.next() * 36, 0.18, 0.8) }, (255, 255, 255))
      }
    }
  }
  var pom: Sprite {
    once("pom") {
      paint(12, 12, scale: s) { g in
        Rand.seed = 4
        for _ in 0..<14 { let a = Rand.next() * 6.3, d = Rand.next() * 2.2; Art.fluff(g, 6 + cos(a) * d, 6 + sin(a) * d, 2.4 + Rand.next() * 0.8, "#ffffff", "#a8b6ca") }
      }
    }
  }

  // MARK: 4 · Sleigh

  /// A reindeer standing or flying. Both have the same plain dark nose (no named character).
  func reindeer(fly: Bool) -> Sprite {
    once("deer\(fly)") {
      paint(25, 23, scale: s, ax: 0, ay: 0) { g in
        let body = hexStops([(0, "#d9a26a"), (0.42, "#a66a3a"), (0.8, "#683a1a"), (1, "#3e210d")])
        func leg(_ pts: [(CGFloat, CGFloat)], _ far: Bool) {
          let p = P().m(pts[0].0, pts[0].1); for q in pts.dropFirst() { p.l(q.0, q.1) }
          g.stroke(p, hex(far ? "#4a2a12" : "#7e4c26"), 1.5, cap: .round, join: .round)
          if !far { let h = P().m(pts[0].0 - 0.4, pts[0].1); for q in pts.dropFirst() { h.l(q.0 - 0.4, q.1) }; g.stroke(h, rgba(255, 214, 170, 0.4), 0.45, cap: .round, join: .round) }
          let (hx, hy) = pts.last!; g.fill(P().ellipse(hx, hy + 0.15, 0.95, 0.6), hex("#22120a"))
        }
        let L: [String: [(CGFloat, CGFloat)]] = fly
          ? ["bf": [(8.2, 15.5), (5.4, 17.6), (2.8, 18)], "ff": [(14.6, 15.6), (17.3, 16.8), (16.6, 19)], "bn": [(6.6, 15.8), (3.8, 17), (1.3, 16.5)], "fn": [(13, 16), (16, 18.2), (14.9, 20)]]
          : ["bf": [(8.3, 15.6), (8.6, 18.6), (8.4, 21.4)], "ff": [(14.6, 15.6), (15, 18.6), (14.9, 21.4)], "bn": [(6.5, 15.8), (6, 18.8), (6.1, 21.6)], "fn": [(12.9, 16), (12.8, 18.8), (12.6, 21.6)]]
        leg(L["bf"]!, true); leg(L["ff"]!, true)
        func antler(_ p: [(CGFloat, CGFloat)], _ tines: [((CGFloat, CGFloat), (CGFloat, CGFloat))], _ far: Bool) {
          for (lw, c) in [(1.25, "#5a3a1c"), (0.72, far ? "#cdb38a" : "#f5e4c0")] as [(CGFloat, String)] {
            let a = P().m(p[0].0, p[0].1).q(p[1].0, p[1].1, p[2].0, p[2].1); for (x, y) in tines { a.m(x.0, x.1).l(y.0, y.1) }
            g.stroke(a, hex(c), lw, cap: .round)
          }
        }
        antler([(19.5, 4.6), (20, 2.2), (22.2, 1.1)], [((20.1, 2.7), (21.9, 3.1))], true)
        antler([(17.8, 4.3), (16.5, 2), (17.6, 0.6)], [((16.9, 2.4), (15.1, 1.5)), ((17.2, 1.4), (18.8, 1.2))], false)
        Art.fluff(g, 4.1, 11.6, 1.35, "#ffffff", "#c9b8a6")
        let torso = P().ellipse(10.4, 13.4, 6.3, 3.85, -0.06)
        let neck = P().m(13.6, 11).q(16, 9.6, 17.2, 6.6).l(19.7, 8.4).q(17.8, 12.4, 15.6, 15.6).close()
        let fill = rad(9, 10.4, 0.5, 11, 13, 8.2, body); g.fill(neck, fill); g.fill(torso, fill)
        g.save(); g.clip(torso); g.blur = 0.6; g.fill(P().ellipse(10.8, 16.9, 5.4, 1.9), rgba(240, 214, 175, 0.75)); g.blur = 0; g.restore()
        Art.sheen(g, 9, 10.6, 3.6, 1.05, 0.32, -0.06)
        g.fill(P().ellipse(18.8, 6.5, 2.95, 2.6, 0.1), rad(18, 5.2, 0.3, 18.8, 6.6, 3.6, body))
        g.fill(P().ellipse(21.4, 7.75, 2.15, 1.55, 0.28), rad(21, 7.2, 0.2, 21.4, 7.8, 2.4, hexStops([(0, "#f3d8b0"), (0.6, "#cf9a64"), (1, "#8a5a32")])))
        g.fill(P().ellipse(16.4, 4.9, 1.65, 0.7, -0.55), hex("#8a5530")); g.fill(P().ellipse(16.5, 4.95, 1, 0.32, -0.55), hex("#e8a890"))
        Art.eyeDot(g, 19.3, 5.9, 0.7); Art.blush(g, 19.7, 7.7, 0.95)
        let nr: CGFloat = 0.82
        g.fill(P().circle(23.35, 7.3, nr), rad(23.1, 7, 0.1, 23.35, 7.3, nr, hexStops([(0, "#8a5a44"), (1, "#1a0c06")])))
        g.fill(P().circle(23.35 - nr * 0.35, 7.3 - nr * 0.4, nr * 0.25), rgba(255, 255, 255, 0.85))
        for (p, w) in [([14.3, 10.4, 15.6, 13.2, 14.5, 16.8], 1.15), ([8.5, 9.7, 9.3, 13.6, 8.7, 17.1], 1.05)] as [([CGFloat], CGFloat)] {
          g.stroke(P().m(p[0], p[1]).q(p[2], p[3], p[4], p[5]), hex("#c4122a"), w, cap: .round)
          g.stroke(P().m(p[0] - 0.3, p[1]).q(p[2] - 0.3, p[3], p[4] - 0.3, p[5]), rgba(255, 140, 140, 0.6), 0.3, cap: .round)
        }
        g.fill(P().circle(15.1, 16.6, 0.95), rad(14.7, 16.2, 0.1, 15.1, 16.6, 1.1, hexStops([(0, "#fff6d4"), (0.4, "#e8bd5a"), (1, "#6a4208")])))
        leg(L["bn"]!, false); leg(L["fn"]!, false)
      }
    }
  }

  var sleigh: Sprite {
    once("sleigh") {
      paint(27, 19, scale: s, ax: 0, ay: 0) { g in
        let run = P().m(1.6, 16.4).l(19.5, 16.4).b(23.8, 16.4, 26, 13.4, 25, 11).b(24.4, 9.6, 22.6, 10, 23, 11.6).m(5.5, 13).l(5.5, 16.4).m(16, 13).l(16, 16.4)
        g.stroke(run, hex("#3a2406"), 1.5, cap: .round)
        g.stroke(run, lin(0, 10, 0, 17, hexStops([(0, "#fff1c8"), (0.45, "#e0b357"), (1, "#7a5012")])), 0.9, cap: .round)
        Art.giftBox(g, 10.2, 3.4, 4.8, 5.6, ["#6fe09a", "#1f8a4a", "#0c4a26"], Art.goldMetal, "#f4d68a")
        Art.giftBox(g, 14.6, 5.2, 4.1, 4, ["#fff0b8", "#e0b050", "#8a5a1a"], Art.redRib, "#e8283a")
        g.fill(P().rrect(9.6, 7.8, 9.8, 2.2, 1), lin(0, 6, 0, 10, hexStops([(0, "#3a8a52"), (1, "#0c3a1c")])))
        let p = P().m(3, 2.5).b(1.6, 2.5, 1.4, 4.2, 2.4, 4.6).l(2.8, 10.5).b(3, 13, 4.6, 13.6, 7, 13.6).l(17.5, 13.6)
          .b(20.5, 13.6, 22, 11.5, 22.4, 8.6).b(22.6, 7, 23.8, 6.2, 24.6, 6.8).b(25.2, 7.4, 24.2, 8.4, 23.6, 7.8)
          .b(22.6, 9.6, 20, 9.4, 18.5, 9.2).l(10.5, 9.2).b(9.2, 9.2, 8.6, 8.4, 8.6, 7).l(8.6, 4.5).b(8.6, 3, 6.5, 2.5, 3, 2.5).close()
        g.fill(p, rad(8, 5, 0.5, 11, 8, 14, hexStops([(0, "#ff7a7a"), (0.35, "#dc1c30"), (0.8, "#8c0818"), (1, "#48030c")])))
        g.save(); g.clip(p); Art.sheen(g, 7, 5.6, 4.6, 1.1, 0.4)
        g.fill(P().rect(0, 10, 27, 4), lin(0, 10, 0, 14, [(0, rgba(0, 0, 0, 0)), (1, rgba(30, 0, 5, 0.5))]))
        let sp = P(); var a: CGFloat = 0
        while a < 10 { let r = 0.2 + a * 0.24; sp.l(13.6 + cos(a + 2) * r, 11.2 + sin(a + 2) * r * 0.75); a += 0.2 }
        sp.m(4.2, 11.6).q(7.4, 12.6, 10.6, 11.4).m(16.8, 11.4).q(19, 12.2, 21, 10.6)
        g.stroke(sp, hex("#f2d38a"), 0.42)
        g.restore()
        g.stroke(p, lin(0, 0, 27, 0, Art.goldMetal), 0.55)
      }
    }
  }

  var cloud: Sprite {
    once("cloud") {
      paint(60, 10, scale: s, ax: 30, ay: 3) { g in
        Rand.seed = 44
        g.blur = 1.2; g.fill(P().ellipse(30, 6.5, 27, 2.6), rgba(10, 20, 45, 0.5)); g.blur = 0
        var x: CGFloat = 6
        while x <= 54 { let r = 2.1 + 1.4 * sin((x - 6) / 48 * .pi) + Rand.next() * 0.6; Art.fluff(g, x, 5.6 - r * 0.35, r); x += 3.2 }
        Art.dots(g, (0..<40).map { _ in (5 + Rand.next() * 50, 2 + Rand.next() * 5, 0.1 + Rand.next() * 0.12, 0.9) }, (255, 255, 255))
      }
    }
  }

  // MARK: 5 · Snowman

  var snowHead: Sprite {
    once("smhead") {
      paint(22, 22, scale: s, ax: 11, ay: 11.5) { g in
        let cx: CGFloat = 11, cy: CGFloat = 11.5, r: CGFloat = 8, ball = P().circle(cx, cy, r)
        g.fill(ball, rad(cx - 2.6, cy - 3.2, 0.4, cx, cy, r * 1.04, hexStops([(0, "#ffffff"), (0.5, "#f1f5fc"), (0.82, "#cdd8ea"), (1, "#9aaecb")])))
        g.save(); g.clip(ball)
        g.blur = 1.1; g.stroke(P().arc(cx, cy, r - 0.5, .pi * 0.55, .pi * 1.1), rgba(255, 196, 130, 0.4), 2); g.blur = 0
        Rand.seed = 61
        Art.dots(g, (0..<80).map { _ in let a = 0.08 + Rand.next() * 0.14; return (cx + (Rand.next() - 0.5) * 2 * r, cy + (Rand.next() - 0.5) * 2 * r, 0.12 + Rand.next() * 0.2, a) }, (120, 140, 175))
        g.restore()
        Art.eyeDot(g, 7.7, 10.3, 1.08); Art.eyeDot(g, 12.3, 10.1, 1.08); Art.blush(g, 5.3, 13.5, 1.5); Art.blush(g, 14.6, 13.1, 1.5)
        for i in 0..<5 {
          let a = .pi * (0.22 + CGFloat(i) * 0.14), x = 9.9 + cos(a) * 3.1, y = 13.3 + sin(a) * 2.1
          g.fill(P().circle(x, y, 0.42), rad(x - 0.15, y - 0.15, 0.02, x, y, 0.5, hexStops([(0, "#6a5a56"), (1, "#0a0606")])))
        }
        g.blur = 0.5; g.fill(P().ellipse(7.2, 14.1, 3.4, 0.7, -0.1), rgba(60, 80, 120, 0.3)); g.blur = 0
        g.fill(P().m(10.7, 11.4).q(6, 12.3, 2.6, 13.3).q(6.2, 13.9, 10.5, 13.7).q(11.4, 12.5, 10.7, 11.4), lin(0, 11.4, 0, 13.8, hexStops([(0, "#ffc27a"), (0.5, "#f57a20"), (1, "#b4440e")])))
        let n = P(); for x: CGFloat in [8.4, 6.6, 4.9] { n.m(x, 12.3 + (8.4 - x) * 0.12).l(x + 0.5, 12.9 + (8.4 - x) * 0.1) }
        g.stroke(n, rgba(150, 60, 10, 0.55), 0.22)
        g.stroke(P().m(10, 11.8).q(6.5, 12.4, 3.8, 13.1), rgba(255, 240, 210, 0.7), 0.25)
      }
    }
  }
  var topHat: Sprite {
    once("tophat") {
      paint(16, 14, scale: s, ax: 8, ay: 11.6) { g in
        g.fill(P().ellipse(8, 11.6, 7.4, 1.55), lin(0, 0, 16, 0, hexStops([(0, "#3a3a44"), (0.45, "#17171c"), (1, "#050506")])))
        let cr = P().m(3.4, 11.5).l(3.8, 2.4).q(8, 1.2, 12.2, 2.4).l(12.6, 11.5).close()
        g.fill(cr, lin(3.4, 0, 12.6, 0, hexStops([(0, "#101014"), (0.3, "#44444e"), (0.5, "#24242c"), (1, "#060608")])))
        g.save(); g.clip(cr); g.fill(P().rect(0, 8.3, 16, 2.3), lin(0, 8.3, 0, 10.6, hexStops([(0, "#ff5a64"), (0.5, "#d0142a"), (1, "#7a0614")]))); g.restore()
        g.fill(P().ellipse(8, 2.3, 4.2, 0.9), hex("#2c2c34"))
        Art.sheen(g, 5.6, 6, 0.6, 3.2, 0.3)
        Art.leaf(g, 11.6, 9.3, 3.8, 1.2, -0.5); Art.leaf(g, 11.6, 9.3, 3.6, 1.2, -1.5, "#45995a"); Art.berry(g, 11.6, 9.5, 0.85); Art.berry(g, 12.6, 8.8, 0.8)
      }
    }
  }
  var scarf: Sprite {
    once("scarf") {
      paint(24, 18, scale: s, ax: 11, ay: 3) { g in
        let red = hexStops([(0, "#ff6a6a"), (0.5, "#d0182c"), (1, "#6e0614")])
        let tail = P().m(14.6, 4.4).l(18.4, 4).q(19.4, 9, 20.4, 13.6).l(16.6, 14.2).q(16.2, 9, 14.6, 4.4)
        g.fill(tail, lin(14.6, 0, 20.4, 0, red))
        g.save(); g.clip(tail); g.fill(P().rect(0, 7.4, 24, 1.3).rect(0, 10.5, 24, 1.3), hex("#1f7a3e")); g.fill(P().rect(0, 4, 24, 1.4), rgba(0, 0, 0, 0.25)); g.restore()
        let fr = P(); for i in 0..<6 { let x = 16.8 + CGFloat(i) * 0.7; fr.m(x, 13.9 - CGFloat(i) * 0.1).l(x - 0.1, 15.4 - CGFloat(i) * 0.1) }
        g.stroke(fr, hex("#b0101f"), 0.45, cap: .round)
        let wrap = P().m(2.4, 1).q(11, 5.4, 19.6, 1).l(19.9, 4.5).q(11, 8.8, 2.1, 4.5).close()
        g.fill(wrap, lin(0, 1, 0, 7, red))
        g.save(); g.clip(wrap)
        g.fill(P().m(6.2, 0).l(7.6, 0).l(7.3, 9).l(5.9, 9).close().m(12.6, 0).l(14, 0).l(13.7, 9).l(12.3, 9).close(), hex("#1f7a3e"))
        let kn = P(); var x: CGFloat = 2.5
        while x < 20 { let o = sin(x / 19 * .pi) * 2.6; kn.m(x, 2.6 + o).l(x + 0.35, 3.4 + o); x += 0.9 }
        g.stroke(kn, rgba(255, 210, 200, 0.35), 0.2)
        Art.sheen(g, 8, 3.2, 4, 0.7, 0.3); g.restore()
      }
    }
  }
  var mitt: Sprite {
    once("mitt") {
      paint(8, 9, scale: s, ax: 4, ay: 4) { g in
        g.fill(P().rrect(1.6, 0.8, 5, 6, 2.5).ellipse(1.7, 4.4, 1.1, 1.8, -0.4), rad(3, 2.4, 0.3, 4, 4, 5, hexStops([(0, "#ff7a7a"), (0.5, "#d0182c"), (1, "#6e0614")])))
        Art.sheen(g, 3.4, 2.4, 1.4, 0.8, 0.35)
        for x: CGFloat in [1.9, 3.3, 4.7, 6.1] { Art.fluff(g, x, 7.4, 1.05) }
      }
    }
  }

  // MARK: 6 · Elf

  var elf: Sprite {
    once("elf") {
      paint(22, 36, scale: s, ax: 11, ay: 1.6) { g in
        func skin(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Ink { rad(x - r * 0.35, y - r * 0.4, r * 0.1, x, y, r * 1.05, hexStops([(0, "#ffe6cf"), (0.55, "#f2b98e"), (1, "#b8714a")])) }
        for (x0, x1, sg) in [(7.6, 7.3, -1), (14.4, 14.7, 1)] as [(CGFloat, CGFloat, CGFloat)] {
          g.stroke(P().m(x0, 13.2).q(x0 + sg * 0.9, 7.5, x1, 3.2), hex("#0e4a26"), 2.6, cap: .round, join: .round)
          g.stroke(P().m(x0 - 0.6, 13).q(x0 + sg * 0.9 - 0.6, 7.5, x1 - 0.6, 3.4), rgba(130, 230, 150, 0.35), 0.7, cap: .round)
          Art.fluff(g, x1, 3.4, 1.25)
          g.fill(P().circle(x1, 1.8, 1.35), skin(x1, 1.8, 1.4))
        }
        for (x0, x1, sg) in [(9.4, 8.6, -1), (12.6, 13.4, 1)] as [(CGFloat, CGFloat, CGFloat)] {
          for i in 0..<7 {
            let u0 = CGFloat(i) / 7, u1 = CGFloat(i + 1) / 7
            g.stroke(P().m(mix(x0, x1, u0), mix(23, 30.2, u0)).l(mix(x0, x1, u1), mix(23, 30.2, u1)), hex(i % 2 == 1 ? "#ffffff" : "#d0182c"), 1.9)
          }
          let sh = P().m(x1 - 1.2, 29.6).l(x1 + 1.2, 29.6).q(x1 + 1.4, 32, x1 + sg * 0.2, 32.1).q(x1 + sg * 3.4, 32.4, x1 + sg * 3.8, 30.4).q(x1 + sg * 2.6, 31, x1 - sg * 1.2, 31.4).close()
          g.fill(sh, lin(0, 29.5, 0, 32.5, hexStops([(0, "#4fc070"), (1, "#0c4a26")])))
          g.fill(P().circle(x1 + sg * 3.8, 30.3, 0.6), rad(x1 + sg * 3.8 - 0.2, 30.2, 0.1, x1 + sg * 3.8, 30.4, 0.7, hexStops([(0, "#fff6d4"), (1, "#a8781a")])))
        }
        let tun = P().m(7.6, 12.6).l(14.4, 12.6).l(16.2, 22.6).l(14.7, 24.6).l(13.2, 22.9).l(11, 24.8).l(8.8, 22.9).l(7.3, 24.6).l(5.8, 22.6).close()
        g.fill(tun, rad(9.5, 15, 0.5, 11, 18, 9, hexStops([(0, "#5fd07e"), (0.5, "#1f8a44"), (1, "#0a3a1c")])))
        g.fill(P().rect(6.6, 18.2, 8.9, 1.6), lin(0, 18.2, 0, 19.9, hexStops([(0, "#5a3418"), (1, "#2a1408")])))
        g.stroke(P().rect(10.1, 18.25, 1.8, 1.5), hex("#f2d07a"), 0.45)
        g.fill(P().m(7.4, 12.4).l(14.6, 12.4).l(13.4, 14.4).l(12.2, 13.2).l(11, 14.6).l(9.8, 13.2).l(8.6, 14.4).close(), hex("#d0182c"))
        for sg: CGFloat in [-1, 1] { g.fill(P().m(11 + sg * 3, 7.6).q(11 + sg * 5.6, 6.2, 11 + sg * 6.2, 5.6).q(11 + sg * 5.2, 9.4, 11 + sg * 3.1, 10.2).close(), skin(11 + sg * 4.4, 8.4, 1.6)) }
        g.fill(P().circle(11, 9.3, 3.55), skin(11, 9.3, 3.6))
        g.fill(P().ellipse(11, 6.6, 3.3, 1.1), hex("#d9762e"))
        Art.eyeDot(g, 9.7, 9.3, 0.6); Art.eyeDot(g, 12.3, 9.3, 0.6); Art.blush(g, 8.6, 10.7, 0.95); Art.blush(g, 13.4, 10.7, 0.95)
        g.stroke(P().arc(11, 10.5, 1.1, 0.3, .pi - 0.3), hex("#7a2a1a"), 0.32, cap: .round)
        let hat = P().m(7.6, 6).q(8.4, 1.2, 12.4, 0.6).q(17.2, 0.4, 18.4, 4.6).q(15.6, 2.4, 13.4, 3.2).q(14.6, 4.6, 14.4, 6).close()
        g.fill(hat, rad(10.5, 2.5, 0.3, 12, 4, 7, hexStops([(0, "#6fe08e"), (0.5, "#1f8a44"), (1, "#0a3a1c")])))
        var x: CGFloat = 7.4; while x <= 14.61 { Art.fluff(g, x, 6.1, 1.05); x += 1.2 }
        g.fill(P().circle(18.5, 5.2, 0.9), rad(18.2, 4.8, 0.1, 18.5, 5.2, 1, hexStops([(0, "#fff6d4"), (0.4, "#e8bd5a"), (1, "#6a4208")])))
      }
    }
  }

  // MARK: 7 · Knitted jumper

  var yarn: Sprite {
    once("yarn") {
      paint(13, 12, scale: s, ax: 6.5, ay: 2.4) { g in
        for (x0, y0, x1, y1) in [(1.2, 1.4, 9.6, 8.6), (11.8, 1, 4.4, 9.2)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
          g.stroke(P().m(x0, y0).l(x1, y1), hex("#c9a26a"), 0.7, cap: .round); g.fill(P().circle(x0, y0, 0.75), hex("#e8324a"))
        }
        let ball = P().circle(6.5, 6.6, 4.3)
        g.fill(ball, rad(5.2, 5, 0.3, 6.5, 6.5, 4.6, hexStops([(0, "#ff8080"), (0.55, "#d0182c"), (1, "#600612")])))
        g.save(); g.clip(ball)
        for i in 0..<9 { g.stroke(P().ellipse(6.5, 6.6, 4.4, 1.6 + CGFloat(i) * 0.3, -0.6 + CGFloat(i) * 0.32), i % 2 == 1 ? rgba(255, 160, 160, 0.55) : rgba(90, 0, 10, 0.45), 0.32) }
        g.restore(); Art.sheen(g, 5, 4.8, 1.5, 0.9, 0.4, -0.5)
      }
    }
  }

  // MARK: 8 · Gingerbread

  func gumdrop(_ c: [String]) -> Sprite {
    once("gum\(c[1])") {
      paint(7, 6.4, scale: s, ax: 3.5, ay: 5) { g in
        let p = P().m(0.5, 5.6).b(0.4, 1.6, 2, 0.4, 3.5, 0.4).b(5, 0.4, 6.6, 1.6, 6.5, 5.6).q(3.5, 6.4, 0.5, 5.6)
        g.fill(p, rad(2.4, 1.8, 0.2, 3.5, 3.4, 3.8, hexStops([(0, c[0]), (0.5, c[1]), (1, c[2])])))
        g.save(); g.clip(p); Rand.seed = 3
        Art.dots(g, (0..<26).map { _ in (Rand.next() * 7, Rand.next() * 6, 0.1 + Rand.next() * 0.12, 0.75) }, (255, 255, 255)); g.restore()
        Art.sheen(g, 2.5, 2, 1, 0.6, 0.7, -0.5)
      }
    }
  }
  var mint: Sprite {
    once("mint") {
      paint(7, 7, scale: s) { g in
        g.fill(P().circle(3.5, 3.5, 3), hex("#fbf7f2"))
        for i in 0..<6 {
          let a = CGFloat(i) * .pi / 3
          g.fill(P().m(3.5, 3.5).q(3.5 + cos(a + 0.5) * 2.4, 3.5 + sin(a + 0.5) * 2.4, 3.5 + cos(a + 0.35) * 3, 3.5 + sin(a + 0.35) * 3).arc(3.5, 3.5, 3, a + 0.35, a + 0.75).close(), hex("#d8142a"))
        }
        g.fill(P().circle(3.5, 3.5, 3), rad(2.4, 2.2, 0.2, 3.5, 3.5, 3.2, [(0, rgba(255, 255, 255, 0.5)), (0.6, rgba(255, 255, 255, 0)), (1, rgba(60, 0, 10, 0.4))]))
        Art.sheen(g, 2.4, 2.1, 1, 0.5, 0.8, -0.6)
      }
    }
  }
  var gingerMan: Sprite {
    once("gbman") {
      paint(17, 21, scale: s, ax: 13.4, ay: 2.8) { g in
        func shape(_ ink: Ink, _ gr: CGFloat) {
          g.fill(P().circle(8, 5.6, 3.5 + gr).rrect(5.2 - gr, 8 - gr, 5.6 + gr * 2, 6.8 + gr * 2, 2.4), ink)
          g.stroke(P().m(9.6, 9.6).l(13.3, 3.2).m(6.2, 9.8).l(2.6, 12.6), ink, 3 + gr * 2, cap: .round)
          g.stroke(P().m(6.6, 14).l(5.2, 18.6).m(9.4, 14).l(10.9, 18.6), ink, 3.3 + gr * 2, cap: .round)
        }
        shape(.color(hex("#5a2a0c")), 0.45)
        shape(rad(6.5, 6, 0.5, 8, 10, 11, hexStops([(0, "#f0ad6c"), (0.5, "#c47838"), (1, "#8a4a1c")])), 0)
        Art.sheen(g, 6.8, 4.4, 1.6, 1, 0.35, -0.4)
        Rand.seed = 21; Art.dots(g, (0..<40).map { _ in (3 + Rand.next() * 11, 3 + Rand.next() * 16, 0.12, 0.35) }, (90, 40, 10))
        let icing = hex("#fffaf2"), z = P()
        for (x0, y0, x1, y1) in [(11.6, 5.4, 12.6, 3.8), (4, 11, 3.2, 12.2), (5.3, 17, 6.6, 17.3), (9.6, 17.3, 10.8, 17)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
          let len = hypot(x1 - x0, y1 - y0)
          for i in 0...6 {
            let u = CGFloat(i) / 6, n: CGFloat = i % 2 == 1 ? 0.55 : -0.55
            let x = mix(x0, x1, u) + n * (y1 - y0) / len, y = mix(y0, y1, u) - n * (x1 - x0) / len
            if i == 0 { z.m(x, y) } else { z.l(x, y) }
          }
        }
        g.stroke(z, icing, 0.42, join: .round)
        Art.eyeDot(g, 6.9, 5, 0.55); Art.eyeDot(g, 9.1, 5, 0.55); Art.blush(g, 6, 6.6, 0.8); Art.blush(g, 10, 6.6, 0.8)
        g.stroke(P().arc(8, 6.2, 1.15, 0.35, .pi - 0.35), icing, 0.42)
        for (y, c1, c2) in [(10, "#ff8a8a", "#d0142a"), (12.4, "#a8f5be", "#1fa04e")] as [(CGFloat, String, String)] {
          g.fill(P().circle(8, y, 0.72), rad(7.8, y - 0.2, 0.05, 8, y, 0.8, hexStops([(0, c1), (1, c2)])))
        }
      }
    }
  }

  // MARK: 9 · Present train

  var loco: Sprite {
    once("loco") {
      paint(19, 11, scale: s, ax: 0, ay: 10.8) { g in
        g.fill(P().rect(0.6, 7.8, 16.6, 1.4), hex("#2a0a0e"))
        g.fill(P().rrect(0.8, 2.4, 6.2, 5.8, 0.5), lin(0.8, 0, 7, 0, hexStops([(0, "#ff7070"), (0.5, "#d0182c"), (1, "#6e0614")])))
        g.fill(P().rrect(0, 1.3, 7.8, 1.4, 0.6), lin(0, 1.2, 0, 2.6, hexStops([(0, "#4fb06a"), (1, "#0c4020")])))
        g.fill(P().rrect(2.2, 3.6, 3.4, 2.3, 0.5), lin(0, 3.6, 0, 6, hexStops([(0, "#fff0b0"), (1, "#f09a30")])))
        g.fill(P().rrect(6.8, 3.8, 9.3, 4.3, 2.1), lin(0, 3.8, 0, 8.2, hexStops([(0, "#7fe09e"), (0.35, "#23874a"), (1, "#0a3a1c")])))
        g.fill(P().rect(9.1, 3.8, 0.6, 4.3).rect(12.3, 3.8, 0.6, 4.3), lin(0, 3.8, 0, 8, hexStops([(0, "#fff1c8"), (0.5, "#c99a45"), (1, "#6a4a10")])))
        g.fill(P().rrect(15.6, 3.6, 1.8, 4.6, 0.8), hex("#1a1a20"))
        g.stroke(P().circle(16.5, 5.9, 0.75), hex("#2f9a52"), 0.5); g.fill(P().circle(16.5, 6.7, 0.3), hex("#ff3040"))
        g.fill(P().m(12.7, 3.9).l(13, 1.7).l(12.2, 0.5).l(15.2, 0.5).l(14.4, 1.7).l(14.7, 3.9).close(), lin(12.2, 0, 15.2, 0, hexStops([(0, "#000000"), (0.4, "#3a3a44"), (1, "#000000")])))
        g.fill(P().rect(12.2, 0.3, 3, 0.45), hex("#e0b050"))
        g.fill(P().arc(10.2, 3.9, 1.1, .pi, 0).close(), rad(9.8, 3.2, 0.1, 10.2, 3.9, 1.2, hexStops([(0, "#fff6d4"), (1, "#a8781a")])))
        g.fill(P().rect(16.2, 2.5, 1.5, 1.3), hex("#d9a840")); g.fill(P().circle(17.5, 3.15, 0.45), hex("#fff4c0"))
        g.fill(P().m(16.4, 8).l(18.8, 10).l(16.2, 10).close(), lin(16.4, 0, 18.8, 0, hexStops([(0, "#d0182c"), (1, "#6e0614")])))
        Art.sheen(g, 10.5, 4.7, 3, 0.5, 0.35); Art.sheen(g, 3, 3, 1.6, 0.4, 0.3)
      }
    }
  }
  func car(_ v: Int) -> Sprite {
    once("car\(v)") {
      paint(11, 10, scale: s, ax: 0, ay: 10) { g in
        g.fill(P().rrect(0.4, 6.4, 10.2, 1.5, 0.4), lin(0, 6.4, 0, 8, hexStops([(0, "#9a3a20"), (1, "#3a1006")])))
        let red = ["#ff8a8a", "#d0182c", "#6e0614"], cream = ["#fff0b8", "#e0b050", "#8a5a1a"]
        switch v {
        case 0: Art.giftBox(g, 1.2, 1.6, 5, 4.8, ["#6fe09a", "#1f8a4a", "#0c4a26"], Art.goldMetal, "#f4d68a"); Art.giftBox(g, 6.6, 3.4, 3.6, 3, red, Art.goldMetal, "#f4d68a")
        case 1: Art.giftBox(g, 1.4, 2.4, 4, 4, cream, Art.redRib, "#e8283a"); Art.giftBox(g, 5.8, 1.2, 4.4, 5.2, ["#ffffff", "#e8e2da", "#9a9088"], Art.redRib, "#e8283a")
        default: Art.giftBox(g, 1.2, 2.6, 8.6, 3.8, red, Art.greenRib, "#4fc070"); Art.giftBox(g, 3.6, 0.2, 3.8, 2.4, cream, Art.redRib, "#e8283a")
        }
      }
    }
  }
  /// A spoked wheel of radius `r` pt, drawn centred.
  func wheel(_ r: CGFloat) -> Sprite {
    once("wheel\(r)") {
      paint(r * 2 + 0.4, r * 2 + 0.4, scale: s) { g in
        let x = r + 0.2, y = r + 0.2
        g.fill(P().circle(x, y, r), rad(x - r * 0.3, y - r * 0.3, r * 0.1, x, y, r, hexStops([(0, "#ff7070"), (0.6, "#b0101f"), (1, "#4a0008")])))
        let sp = P(); for i in 0..<4 { let b = CGFloat(i) * .pi / 2; sp.m(x, y).l(x + cos(b) * r * 0.8, y + sin(b) * r * 0.8) }
        g.stroke(sp, hex("#f2d07a"), r * 0.18)
        g.fill(P().circle(x, y, r * 0.25), hex("#fff1c8"))
      }
    }
  }
}
