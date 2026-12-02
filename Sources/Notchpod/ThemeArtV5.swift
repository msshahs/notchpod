import CoreGraphics
import Foundation

// v5 pieces from the approved holiday design: tree, gift, bell, Santa (+ arm, sleigh bells), hill with a portal.

extension Art {
  // MARK: Ornaments

  static let treeLights: [(CGFloat, CGFloat, String)] = [(12, 9, "gold"), (16.5, 12, "red"), (10, 17.5, "blue"), (15, 16, "green"), (19.5, 22, "gold"),
                                                         (12, 21, "red"), (8, 27, "green"), (16, 26, "blue"), (21.5, 28.5, "red")]
  var tree: Sprite {
    once("tree") {
      paint(28, 36, scale: s, ax: 14, ay: 18) { g in
        g.fill(P().rect(12, 29, 4, 5), lin(12, 0, 16, 0, hexStops([(0, "#3a210f"), (0.5, "#7a4a22"), (1, "#2a160a")])))
        for i in 0..<3 {
          let top = 4 + CGFloat(i) * 7.5, bot = 15 + CGFloat(i) * 7.5, hw = 6.5 + CGFloat(i) * 3.6
          let p = P().m(14, top).q(14 - hw * 0.45, top + (bot - top) * 0.5, 14 - hw, bot)
          for k in 0..<4 { let x0 = 14 - hw + CGFloat(k) * hw / 2; p.q(x0 + hw / 4, bot + 1.6, x0 + hw / 2, bot) }
          p.q(14 + hw * 0.45, top + (bot - top) * 0.5, 14, top)
          g.fill(p, lin(14 - hw, 0, 14 + hw, 0, hexStops([(0, "#3f8a52"), (0.45, "#1d5b33"), (1, "#0a2a17")])))
          g.save(); g.clip(p)
          let sn = P(); for k in 0..<4 { let x0 = 14 - hw + CGFloat(k) * hw / 2; sn.ellipse(x0 + hw / 4, bot - 0.3, hw / 4.4, 1.1) }
          g.fill(sn, rgba(240, 246, 255, 0.92)); g.restore()
        }
        for (x, y, c) in [(11, 13, "#d8141f"), (17.5, 19.5, "#e9c77b"), (9, 25, "#e9c77b"), (19, 27.5, "#d8141f"), (14.5, 22.5, "#d8141f")] as [(CGFloat, CGFloat, String)] {
          g.fill(P().circle(x, y, 1.2), rad(x - 0.4, y - 0.4, 0.1, x, y, 1.3, hexStops([(0, "#ffffff"), (0.3, c), (1, "#3a0a05")])))
        }
        let st = star(4.2, "#fff0b8", "#c9922e")
        g.image(st.image, CGRect(x: 9.8, y: 0, width: st.size.width, height: st.size.height))
      }
    }
  }

  var giftBody: Sprite {
    once("giftBody") {
      paint(26, 20, scale: s, ax: 13, ay: 0) { g in
        let box = P().m(2, 0).l(24, 0).l(24, 17).arc(22, 17, 2, 0, .pi / 2).l(4, 19).arc(4, 17, 2, .pi / 2, .pi).close()
        g.fill(box, lin(0, 0, 26, 0, hexStops([(0, "#f24a52"), (0.5, "#c41628"), (1, "#6e0614")])))
        g.fill(P().rect(2, 0, 22, 4), lin(0, 0, 0, 4, [(0, rgba(0, 0, 0, 0.45)), (1, rgba(0, 0, 0, 0))]))
        g.fill(P().rect(10.8, 0, 4.4, 19), lin(10.5, 0, 15.5, 0, Art.goldMetal))
      }
    }
  }
  var giftLid: Sprite {
    once("giftLid") {
      paint(30, 14, scale: s, ax: 15, ay: 13.5) { g in
        for sx: CGFloat in [1, -1] {
          g.save(); g.translate(15, 7.6); g.scale(sx, 1)
          g.fill(P().m(0, 0).b(-2, -6, -9, -7, -8.5, -2.5).b(-8, 0, -3, 0.5, 0, 0), lin(-9, 0, 0, 0, hexStops([(0, "#7a5418"), (0.4, "#ffe7a8"), (1, "#b8872f")])))
          g.restore()
        }
        g.fill(P().rrect(1, 7.5, 28, 6, 1.2), lin(0, 0, 30, 0, hexStops([(0, "#ff6a70"), (0.5, "#dc2234"), (1, "#7e0818")])))
        g.fill(P().rect(12.8, 7.5, 4.4, 6), lin(12.5, 0, 17.5, 0, Art.goldMetal))
        g.fill(P().circle(15, 7.6, 1.9), rad(14.5, 7, 0.2, 15, 7.6, 2.2, hexStops([(0, "#fff4cf"), (1, "#a57a28")])))
      }
    }
  }

  var bell: Sprite {
    once("bell") {
      paint(16, 17, scale: s, ax: 8, ay: 3) { g in
        Art.leaf(g, 8, 3.4, 5.2, 1.7, .pi + 0.45); Art.leaf(g, 8, 3.4, 5.2, 1.7, -0.45, "#45995a")
        g.fill(P().circle(8, 10.4, 5.6), rad(6, 7.4, 0.5, 8, 10.2, 6.4, hexStops([(0, "#fff6d4"), (0.25, "#f2cf72"), (0.7, "#b8862a"), (1, "#5a3a08")])))
        let rim = P()
        rim.p.addArc(center: .zero, radius: 1, startAngle: 0.1, endAngle: .pi - 0.1, clockwise: false, transform: CGAffineTransform(translationX: 8, y: 10.4).scaledBy(x: 5.5, y: 1.3))
        g.stroke(rim, rgba(90, 60, 10, 0.55), 0.45)
        g.fill(P().rrect(4.6, 12, 6.8, 1, 0.5).circle(4.9, 12.5, 0.85).circle(11.1, 12.5, 0.85).rect(7.6, 12.4, 0.8, 3), hex("#3a2404"))
        Art.sheen(g, 6, 8.2, 2, 1.2, 0.85, -0.6)
        Art.berry(g, 7.1, 4.4, 1.15); Art.berry(g, 9.1, 4.1, 1.1)
      }
    }
  }

  // MARK: Santa

  /// Where `santaArm`'s anchor goes, relative to `santa`'s anchor; the mitten is `santaHand` along the arm.
  static let santaShoulder = CGPoint(x: 17.3, y: 4.6), santaHand: CGFloat = 5.55

  var santa: Sprite {
    once("santa") {
      paint(27, 20, scale: s, ax: 0, ay: 8) { g in
        g.translate(0, 8)
        g.fill(P().ellipse(5.4, 1.6, 3.3, 3.4, -0.15), rad(4.2, -0.4, 0.3, 5.4, 1.6, 4.4, hexStops([(0, "#e0b070"), (0.55, "#a06a34"), (1, "#4a2a10")])))
        Art.giftBox(g, 2.6, -3.2, 3.6, 2.8, ["#6fe09a", "#1f8a4a", "#0c4a26"], Art.goldMetal, "#f4d68a")
        Art.giftBox(g, 5.9, -2.2, 2.8, 2.2, ["#fff0b8", "#e0b050", "#8a5a1a"], Art.redRib, "#e8283a")
        let coat = P().ellipse(14.2, 6.6, 4.4, 4.6), ink = hex("#1a1210")
        g.fill(coat, rad(12.4, 4.2, 0.4, 14.2, 6.6, 5.6, hexStops([(0, "#ff7070"), (0.45, "#d41a2a"), (1, "#5a040c")])))
        g.save(); g.clip(coat)
        g.fill(P().rect(9, 7.4, 11, 1.4), ink)
        g.fill(P().rect(13.9, 7.15, 1.9, 1.9), lin(13.8, 0, 15.8, 0, Art.goldMetal)); g.fill(P().rect(14.4, 7.6, 0.9, 1), ink)
        g.restore()
        var fy: CGFloat = 3.6; while fy < 7.2 { Art.fluff(g, 16.9, fy, 0.62); fy += 0.8 }
        let hx: CGFloat = 15.2, hy: CGFloat = 0.9, hr: CGFloat = 2.8
        g.fill(P().circle(hx, hy, hr), rad(hx - 0.9, hy - 1, 0.2, hx, hy, hr * 1.05, hexStops([(0, "#ffe8d4"), (0.6, "#f4b48e"), (1, "#c27650")])))
        for (x, y, r) in [(13, 2.7, 1.25), (14, 3.9, 1.55), (15.5, 4.5, 1.7), (17, 3.8, 1.45), (17.8, 2.6, 1.05), (15.2, 3, 1.5)] as [(CGFloat, CGFloat, CGFloat)] { Art.fluff(g, x, y, r) }
        Art.fluff(g, 15.7, 2.15, 0.95); Art.fluff(g, 17.1, 2.05, 0.85)
        g.fill(P().circle(16.45, 1.3, 0.62), rad(16.3, 1.05, 0.05, 16.45, 1.3, 0.75, hexStops([(0, "#ffc8b8"), (0.5, "#f08a80"), (1, "#b8504a")])))
        Art.eyeDot(g, 15.1, 0.2, 0.44); Art.eyeDot(g, 17.05, 0.15, 0.4)
        Art.blush(g, 14.1, 1.6, 0.7); Art.blush(g, 18, 1.35, 0.45)
        g.stroke(P().m(14.4, -0.7).l(15.6, -0.95).m(16.6, -0.95).l(17.5, -0.78), hex("#f4f6fa"), 0.38, cap: .round)
        let red = rad(14, -4.4, 0.2, 14.4, -2.2, 4.8, hexStops([(0, "#ff7070"), (0.45, "#d41a2a"), (1, "#6a0610")]))
        g.fill(P().m(13.6, -3.9).q(11.2, -5.4, 9.9, -2.9).l(11.4, -2.3).q(12.2, -3.2, 14.3, -2.7).close(), red)
        g.fill(P().m(12.3, -1.1).b(12.4, -4.4, 15.6, -6, 18.1, -1.2).close(), red)
        Art.sheen(g, 14.4, -3.6, 1.4, 0.6, 0.35, -0.3)
        var bx: CGFloat = 12.2; while bx <= 18.2 { Art.fluff(g, bx, -1.25 + (bx - 15.2) * (bx - 15.2) * 0.02, 0.82); bx += 0.75 }
        Art.fluff(g, 10, -2.6, 1.15)
      }
    }
  }
  /// The waving arm along +x, anchored at the shoulder; rotate it about the anchor.
  var santaArm: Sprite {
    once("santaArm") {
      paint(8, 4, scale: s, ax: 1.2, ay: 2) { g in
        g.translate(1.2, 2)
        let L: CGFloat = 4.4, gx = Art.santaHand
        g.stroke(P().m(0, 0).l(L, 0), hex("#6a0610"), 2.2, cap: .round)
        g.stroke(P().m(-0.15, -0.2).l(L - 0.15, -0.2), hex("#d81c2c"), 1.5, cap: .round)
        Art.fluff(g, L, 0, 0.78)
        g.fill(P().circle(gx, 0, 0.9), rad(gx - 0.3, -0.3, 0.05, gx, 0, 1, hexStops([(0, "#ffffff"), (1, "#aab4c6")])))
      }
    }
  }
  /// A round sleigh bell anchored where it hangs.
  func jingleBell(_ r: CGFloat) -> Sprite {
    once("jbell\(r)") {
      let ax = r + 0.5, ay = r * 0.31 + 0.5
      return paint(2 * r + 1, r * 2.36 + 1, scale: s, ax: ax, ay: ay) { g in
        g.translate(ax, ay)
        g.stroke(P().arc(0, r * 0.15, r * 0.32, .pi, 0), hex("#b08a3a"), r * 0.28, cap: .round)   // round: the design inherits santaArm's cap
        g.fill(P().circle(0, r * 1.05, r), rad(-r * 0.35, r * 0.65, r * 0.1, 0, r * 1.05, r * 1.1, hexStops([(0, "#fff6d4"), (0.35, "#f2cf72"), (0.8, "#a87a22"), (1, "#4a3006")])))
        g.stroke(P().m(-r * 0.55, r * 1.42).l(r * 0.55, r * 1.42), rgba(60, 36, 4, 0.85), r * 0.2, cap: .round)
        g.fill(P().circle(-r * 0.36, r * 0.66, r * 0.2), rgba(255, 255, 255, 0.9))
      }
    }
  }

  // MARK: Train hill

  static let portal = (cx: CGFloat(28), w: CGFloat(6.6), h: CGFloat(16.5))
  /// The portal opening (or, with `grow`, the stone ring around it) standing on `base`.
  static func archPath(_ cx: CGFloat, _ base: CGFloat, _ grow: CGFloat = 0) -> P {
    let w = portal.w + grow, top = base - portal.h + portal.w
    return P().m(cx - w, base).l(cx - w, top).arc(cx, top, w, .pi, 0).l(cx + w, base).close()
  }

  var hill: Sprite {
    once("hill") {
      let W: CGFloat = 40, H: CGFloat = 31, base = H - 0.5
      return paint(W, H, scale: s, ax: 0, ay: base) { g in
        let body = P().m(0, base).l(5, 19).l(8.5, 15.5).l(13.5, 4.5).q(15.5, 0.8, 17.5, 3.6).l(22, 9.5).l(25.5, 8).l(33, 13).q(38.5, 17, 38.5, base).close()
        g.fill(body, rad(12, 8, 1, 18, 16, 27, hexStops([(0, "#8a7a6c"), (0.45, "#55483e"), (1, "#1e1812")])))
        g.fill(body, lin(9, 0, 22, 0, [(0, rgba(255, 240, 220, 0.16)), (0.5, rgba(255, 240, 220, 0)), (1, rgba(0, 0, 0, 0.28))]))
        g.save(); g.clip(body)
        Rand.seed = 17
        for _ in 0..<40 {
          let x = Rand.next() * W, y = 9 + Rand.next() * 22, r = 0.8 + Rand.next() * 2.2
          let c: RGB = Rand.next() < 0.5 ? (200, 180, 160) : (12, 8, 4), a = 0.14 + Rand.next() * 0.2
          g.fill(P().ellipse(x, y, r, r * 0.7, Rand.next() * 3), rgba(c, a))
        }
        let cap = P().m(0, 13); var x: CGFloat = 0
        while x <= W {
          let step: CGFloat = x.truncatingRemainder(dividingBy: 2.4) < 1.2 ? 1.6 : -0.4
          cap.l(x, 8.5 + abs(x - 15.5) * 0.32 + step + (Rand.hash(x) - 0.5) * 0.9); x += 1.2
        }
        cap.l(W, 0).l(0, 0).close()
        g.fill(cap, lin(0, 2, 0, 14, hexStops([(0, "#ffffff"), (0.6, "#e6eef8"), (1, "#a9bad4")])))
        g.blur = 0.8; g.fill(P().ellipse(13, 5.5, 7, 2, -0.1), rgba(255, 255, 255, 0.55)); g.blur = 0
        for (px, py, k) in [(6, 22, 0.9), (9.5, 25, 1.1), (36.5, 13.5, 0.7)] as [(CGFloat, CGFloat, CGFloat)] {
          g.fill(P().m(px, py - 6 * k).l(px + 2.4 * k, py).l(px - 2.4 * k, py).close(), hex("#0e3a22"))
          g.fill(P().m(px, py - 6 * k).l(px + 1.2 * k, py - 3.2 * k).l(px - 1.2 * k, py - 3.2 * k).close(), rgba(240, 246, 255, 0.9))
        }
        g.restore()
        let (cx, w, h) = Art.portal, cy = base - h + w, ring = Art.archPath(cx, base, 2.4)
        g.blur = 0.75; g.fill(ring, rgba(0, 0, 0, 0.5)); g.blur = 0   // the design's shadowBlur 1.5pt
        g.fill(ring, lin(cx - w - 3, 0, cx + w + 3, 0, hexStops([(0, "#8a8f9c"), (0.5, "#c9ccd4"), (1, "#6a6f7c")])))
        let mortar = P()
        for i in 0...8 { let a = .pi + CGFloat(i) * .pi / 8; mortar.m(cx + cos(a) * w, cy + sin(a) * w).l(cx + cos(a) * (w + 2.4), cy + sin(a) * (w + 2.4)) }
        var y = cy + 3; while y < base { for sg: CGFloat in [-1, 1] { mortar.m(cx + sg * w, y).l(cx + sg * (w + 2.4), y) }; y += 3 }
        g.stroke(mortar, rgba(40, 42, 52, 0.7), 0.3)
        let key = P().m(cx - 1.5, base - h - 2.6).l(cx + 1.5, base - h - 2.6).l(cx + 1, base - h + 0.6).l(cx - 1, base - h + 0.6).close()
        g.fill(key, lin(cx - 1.6, 0, cx + 1.6, 0, hexStops([(0, "#9a9fac"), (0.5, "#eef0f4"), (1, "#7a7f8c")])))
        for sg: CGFloat in [-1, 1] { Art.fluff(g, cx + sg * (w + 0.8), cy - 3.6, 1.2) }
        g.stroke(P().circle(cx, base - h - 5.2, 1.9), hex("#1f6a38"), 0.9)
        g.stroke(P().arc(cx, base - h - 5.2, 1.9, .pi * 1.1, .pi * 1.7), hex("#4fae68"), 0.35)
        Art.berry(g, cx - 0.5, base - h - 3.4, 0.5); Art.berry(g, cx + 0.5, base - h - 3.5, 0.48)
        g.blend(.destinationOut); g.fill(Art.archPath(cx, base), hex("#000000")); g.blend(.normal)
      }
    }
  }

  // MARK: Shared small pictures (one image for every bulb glow or glint of a kind)

  func lightSprite(_ c: RGB, _ d: CGFloat) -> Sprite {
    once("light\(c.0),\(c.1),\(c.2),\(d)") { paint(d, d, scale: s) { $0.glow(c, d / 2, d / 2, d, d, 0.7) } }
  }
  func glintSprite(_ L: CGFloat, _ c: RGB) -> Sprite {
    let e = L + 6
    return once("glint\(L),\(c.0)") { paint(2 * e, 2 * e, scale: s) { $0.glint(e, e, 0.5, L, c) } }
  }
  /// A small round clump of snow (falls off when the pointer sweeps the edge).
  var snowball: Sprite { once("snowball") { paint(8, 8, scale: s) { Art.fluff($0, 4, 4, 3.4) } } }
}
