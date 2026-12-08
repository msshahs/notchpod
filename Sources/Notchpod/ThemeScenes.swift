import CoreGraphics
import NotchpodCore

// Where each look puts its pieces for one island shape. Coordinates are island-local: x from the island's centre, y down
// from the top of the screen (DecorGeometry). Still pieces are baked into a few pictures per group (left, right, centre,
// hat, parked sleigh); moving pieces become their own layers (ThemeDecor). Groups follow the island as it morphs.

struct Piece {
  enum Kind {
    case paint(@MainActor (Pen) -> Void)
    /// A big soft light, drawn by Core Animation (no bitmap): colour, opacity.
    case glow(RGB, CGFloat)
    /// The train on its shelf (a clipped layer with wheels, see ThemeDecor).
    case train(TrainSpec)
  }
  enum Motion: Equatable {
    case still
    case swing(CGFloat)          // a pendulum kick (rad/s) around `pivot`
    case wave                    // the snowman's arm
    case pop                     // jumps out a little and back
    case sparkle(Double)         // hidden at rest, glints in a burst (or now and then, Live) after this delay
    case light(Double)           // a bulb's extra glow: hidden at rest, twinkles in a burst / slowly when Live
    case parked                  // the sleigh at rest: hides while it flies in
    case cloud                   // the parked sleigh's cloud: only when it parks under the menu bar
    case santa                   // Santa's arm: waves when the pointer is over the sleigh
    case sweep                   // a snow strip the pointer can sweep off; it settles back
  }
  enum Tint { case palette, primary }
  var rect: CGRect
  var kind: Kind
  var back = false               // behind the island (never drawn over it)
  var motion = Motion.still
  var pivot = CGPoint.zero
  /// nil: by position (left, right or centre; a piece spanning the centre is split into two halves).
  var group: DecorGroup?
  /// May draw over the menu bar beside the island (the hat; a sleigh parked in a measured empty gap).
  var overMenuBar = false
  /// Christmas Complete's ornament fly-in: starts here (island-local) after `delay` s.
  var from: CGPoint?
  var delay = 0.0
  /// Soft glows: painted at 1 px per point (a quarter of the memory on Retina, looks the same).
  var lowRes = false
  /// Everyday looks: a white picture coloured by the album (a gradient of its colours, or its main colour).
  var tint: Tint?
  /// Dot glyph: the bright dots, seen only through the pointer's lens and the event waves.
  var lens = false
  /// A shared picture (a light's glow, a glint) filling `rect`: one image for many layers, nothing painted.
  var shared: Sprite?
  var layered: Bool { motion != .still || from != nil || tint != nil || lens || shared != nil }
}

struct TrainSpec { let x0: CGFloat, x1: CGFloat, y: CGFloat, park: CGFloat, scale: CGFloat }

struct Scene {
  enum Rim { case aurora, graphite, dots }
  enum Flight { case straight, loop }
  var pieces: [Piece] = []
  /// Falling flakes for a burst (and a few drifting ones, Live): sprites (several kinds mix).
  var snow: [Sprite] = []
  /// The sleigh's parking spot (team origin), if this look has one, and how it flies in.
  var sleighPark: CGPoint?
  var flight = Flight.straight
  /// Everyday looks: a line round the island that morphs with it (and the pointer's light on it).
  var rim: Rim?
  /// The train runs behind the hills: the centre group draws below the halves.
  var centreBelow = false
  /// A colour for the island's open-state accents (music bar, timer done), if the look has one.
  var accent: RGB?
}

@MainActor enum Scenes {
  /// The sleigh and two reindeer, origin at the sleigh's tail on the ground, facing right (62 × 22 pt).
  static let bellsX: [CGFloat] = [5.6, 9.8, 14, 18.2]
  /// `santa`: Christmas Complete's team (Santa, his sack, sleigh bells); `arm`: his arm at rest in the picture.
  static func team(_ art: Art, fly: Bool, santa: Bool = false, arm: Bool = true) -> @MainActor (Pen) -> Void {
    let sl = art.sleigh, deer = art.reindeer(fly: fly), sa = santa ? art.santa : nil, bell = art.jingleBell(1.35), sarm = art.santaArm
    return { g in
      if let sa { g.put(sa, 0, -17.2) }
      g.put(sl, 0, -17.2)
      if santa {
        let strap = P().m(3.4, -5.8); for bx in bellsX { strap.l(bx, -5.3) }; strap.l(21, -6.2)
        g.stroke(strap, rgba(200, 160, 80, 0.9), 0.35)
        for bx in bellsX { g.put(bell, bx, -5.3) }
        if arm { g.put(sarm, Art.santaShoulder.x, Art.santaShoulder.y - 17.2, rot: 0.55) }
      }
      g.stroke(P().m(23.4, -9.6).q(29, -7, 34.6, -8.8).q(43, -7.6, 51.6, -8.8), rgba(240, 205, 120, 0.95), 0.5)
      g.put(deer, 20, -21.8); g.put(deer, 37, -21.8)
      g.save(); g.blend(.plusLighter); g.glow(Art.col["gold"]!, 15.1 + 37, -21.8 + 16.6, 9, 9, 0.6); g.restore()   // a warm glow on the front reindeer's bell
    }
  }

  /// `notch`: the island sits on a hardware notch (pieces beside it keep clear of the camera housing).
  static func build(_ theme: ThemeChoice, shape s: ShapeSize, menuBar: CGFloat, art: Art, statusLeft: CGFloat? = nil, notch: Bool = true) -> Scene {
    var b = Builder(s: s, menuBar: menuBar, art: art, notch: notch)
    switch theme {
    case .everyday(.glow): b.aurora()
    case .everyday(.clean): b.graphite()
    case .everyday(.playful): b.dotGlyph()
    case .everyday: break
    case .christmas(let look): b.christmas(look, statusLeft: statusLeft)
    }
    return b.scene
  }
}

extension Builder {
  mutating func christmas(_ look: ChristmasLook, statusLeft: CGFloat?) {
    switch look {
    case .complete: complete(statusLeft: statusLeft)
    case .c1: classic(strip: art.snow(41, big: false))
    case .c1a: classic(strip: art.thinSnow(drips: false), off: 3)
    case .c1b: classic(strip: art.thinSnow(drips: true), period: 36, off: 3.4, hang: [0])
    case .c1c: classic(strip: nil, puffs: 1.4, bulbScale: 0.72, period: 22, off: 2.6, hang: [0, 2], holly2: true, hollyScale: 0.9)
    case .c2: elegant()
    case .c2a: elegant(gk: 0.55, hang: [0, 3])
    case .c2b: elegant(garland: .none, hang: [0, 1, 3, 4], fairyEvery: 2, bowScale: 0.85)
    case .c2c: elegant(garland: .corners, gk: 0.8, hang: [0, 3], star: true)
    case .c3: playful(strip: art.snow(77, big: true))
    case .c3a: playful(strip: art.thinSnow(drips: false), caneDy: -1)
    case .c3b: playful(strip: art.thinSnow(drips: true), caneDy: -0.5)
    case .c3c: playful(strip: nil, puffs: 1.6, caneDy: -1)
    case .sleigh: sleigh()
    case .snowman: snowman()
    case .elf: elf()
    case .jumper: jumper()
    case .gingerbread: gingerbread()
    case .train: train()
    }
  }
}

@MainActor struct Builder {
  let s: ShapeSize, menuBar: CGFloat, art: Art, notch: Bool
  var scene = Scene()
  init(s: ShapeSize, menuBar: CGFloat, art: Art, notch: Bool = true) { self.s = s; self.menuBar = menuBar; self.art = art; self.notch = notch }

  var half: CGFloat { DecorGeometry.halfWidth(s) }
  func edge(_ x: CGFloat) -> CGFloat? { DecorGeometry.edgeY(s, x) }

  @discardableResult
  mutating func add(_ rect: CGRect, back: Bool = false, motion: Piece.Motion = .still, pivot: CGPoint = .zero, group: DecorGroup? = nil,
                    overMenuBar: Bool = false, _ draw: @escaping @MainActor (Pen) -> Void) -> Int {
    scene.pieces.append(Piece(rect: rect.integral, kind: .paint(draw), back: back, motion: motion, pivot: pivot, group: group, overMenuBar: overMenuBar))
    return scene.pieces.count - 1
  }
  /// A sprite with its anchor at (x, y); `sh`: a soft contact shadow.
  @discardableResult
  mutating func sprite(_ sp: Sprite, _ x: CGFloat, _ y: CGFloat, rot: CGFloat = 0, sc: CGFloat = 1, sh: CGFloat = 0, flip: Bool = false,
                       back: Bool = false, motion: Piece.Motion = .still, pivot: CGPoint? = nil, group: DecorGroup? = nil, overMenuBar: Bool = false) -> Int {
    let e = sp.ext * sc + 2 + sh * 2
    return add(CGRect(x: x - e, y: y - e, width: 2 * e, height: 2 * e), back: back, motion: motion, pivot: pivot ?? CGPoint(x: x, y: y), group: group,
               overMenuBar: overMenuBar) { g in
      if sh > 0 { g.putS(sp, x, y, rot: rot, sc: sc, sh: sh) } else { g.put(sp, x, y, rot: rot, sc: sc, flip: flip) }
    }
  }
  /// A sprite hanging on a thread from (x, ay): one swinging piece.
  mutating func hanging(_ sp: Sprite, x: CGFloat, ay: CGFloat, len: CGFloat, thread: CGColor, kick: CGFloat, sc: CGFloat = 1) {
    let e = sp.ext * sc + 2
    add(CGRect(x: x - e, y: ay - 1, width: 2 * e, height: len + e + 1), motion: .swing(kick), pivot: CGPoint(x: x, y: ay)) { g in
      g.stroke(P().m(x, ay).l(x, ay + len), thread, 0.4)
      g.put(sp, x, ay + len, sc: sc)
    }
  }
  mutating func glow(_ c: RGB, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ a: CGFloat, back: Bool = true) {
    scene.pieces.append(Piece(rect: CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h), kind: .glow(c, a), back: back))
  }
  mutating func sparkle(_ x: CGFloat, _ y: CGFloat, delay: Double, L: CGFloat = 5, c: RGB = (255, 236, 190), back: Bool = false,
                        group: DecorGroup? = nil, overMenuBar: Bool = false) {
    var y = y
    if let ed = edge(x) { y = max(y, ed + max(5, 0.7 * L)) }   // the glint's light stays below the island's edge
    let e = L + 6, i = add(CGRect(x: x - e, y: y - e, width: 2 * e, height: 2 * e), back: back, motion: .sparkle(delay), group: group, overMenuBar: overMenuBar) { _ in }
    scene.pieces[i].rect = CGRect(x: x - e, y: y - e, width: 2 * e, height: 2 * e)
    scene.pieces[i].shared = art.glintSprite(L, c)
  }
  mutating func light(_ c: RGB, _ x: CGFloat, _ y: CGFloat, _ d: CGFloat, delay: Double) {
    let i = add(CGRect(x: x - d / 2, y: y - d / 2, width: d, height: d), motion: .light(delay)) { _ in }
    scene.pieces[i].rect = CGRect(x: x - d / 2, y: y - d / 2, width: d, height: d)
    scene.pieces[i].shared = art.lightSprite(c, d)
  }

  /// A strip bent along the lower edge: it follows the corners and thins where the edge turns vertical.
  mutating func bend(_ st: Strip, amt: ((CGFloat) -> CGFloat)? = nil, sweep: Bool = false) {
    let pts = DecorGeometry.edgeWalk(s, step: 1.5), sp = st.sprite, L = Art.stripLength, px = CGFloat(sp.image.width) / sp.size.width
    guard let first = pts.first, let last = pts.last else { return }
    let minY = pts.map(\.y).min() ?? s.height
    add(CGRect(x: first.x - 14, y: minY - st.top - 6, width: last.x - first.x + 28, height: s.height - minY + sp.size.height + 12),
        motion: sweep ? .sweep : .still) { g in
      for p in pts {
        let k = pow(cos(p.angle), 1.8) * (amt?(p.x) ?? 1); guard k >= 0.05 else { continue }
        let w = 2 * (p.radius > 0 && p.angle != 0 ? 1 + sp.size.height / p.radius * 0.8 : 1)
        var su = (p.u + L / 2).truncatingRemainder(dividingBy: L - w); if su < w / 2 { su += L - w }
        guard let slice = sp.image.cropping(to: CGRect(x: ((su - w / 2) * px).rounded(.down), y: 0, width: (w * px).rounded(.up), height: CGFloat(sp.image.height))) else { continue }
        g.save(); g.translate(p.x, p.y); g.rotate(p.angle); g.scale(1, k)
        g.image(slice, CGRect(x: -w / 2, y: -st.top, width: w, height: sp.size.height)); g.restore()
      }
    }
  }
  /// A snow clump on each lower corner, tilted with the corner.
  mutating func cornerPuffs(_ sc: CGFloat) {
    let b = max(0.01, min(s.bottomRadius, s.height - min(s.topRadius, s.width / 4))), flat = half - b, a: CGFloat = 0.62
    for sg: CGFloat in [-1, 1] { sprite(art.puff, sg * (flat + b * sin(a)), s.height - b + b * cos(a) + 0.6, rot: -sg * a * 0.75, sc: sc) }
  }
  mutating func warmBack(_ c: RGB = Art.col["warm"]!, dy: CGFloat, a: CGFloat) {
    glow(c, 0, s.height + dy, s.width * 1.1 + 120, 70 + s.height * 0.3, a)
  }

  // MARK: 1 · Cosy classic

  mutating func classic(strip snowStrip: Strip?, puffs: CGFloat? = nil, bulbScale bs: CGFloat = 1, period per: CGFloat = 28, off: CGFloat = 4.5,
                        hang: [Int]? = nil, holly2: Bool = false, hollyScale: CGFloat = 1) {
    let colors = ["red", "green", "gold", "blue"], sag = 6.5 * bs, h = half, s = self.s
    let wy = { (x: CGFloat) -> CGFloat? in
      guard let e = DecorGeometry.edgeY(s, x) else { return nil }
      let u = ((x / per).truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1)
      return e + off + sag * sin(.pi * u)
    }
    warmBack(dy: 14, a: 0.2)
    scene.snow = [art.flake((255, 204, 140)), art.flake(Art.col["cool"]!)]
    var bulbs: [(CGFloat, String)] = []
    let hb = h - 7, hr = h - 30
    var k = Int(((-hb - per / 4) / (per / 2)).rounded(.up))
    while per / 4 + CGFloat(k) * per / 2 < hr { let x = per / 4 + CGFloat(k) * per / 2; if x > -hb { bulbs.append((x, colors[((k % 4) + 4) % 4])) }; k += 1 }
    // the wire
    add(CGRect(x: -h, y: s.height - 30, width: 2 * h, height: 50)) { g in
      let p = P(); var x = -(h - 2); var first = true
      while x <= h - 2 { if let y = wy(x) { if first { p.m(x, y) } else { p.l(x, y) }; first = false }; x += 1.2 }
      g.stroke(p, hex("#0c2414"), 0.8)
    }
    // baubles behind the snow, so their threads come out of it
    let all: [(CGFloat, CGFloat, Sprite)] = [(-15, 15, art.bauble(Art.redGlass, Art.redRim, 6.5)),
                                             (-24, 7, art.bauble(["#fff3c8", "#e2b456", "#8a5a1e", "#3a2206"], rgba(255, 120, 90, 0.8), 4.8)),
                                             (-7, 5, art.bauble(Art.redGlass, Art.redRim, 3.8))]
    for (i, (dx, len, img)) in all.enumerated() where hang?.contains(i) ?? true {
      let x = h + dx; guard let e = edge(x) else { continue }
      hanging(img, x: x, ay: e + 2, len: len, thread: rgba(230, 200, 130, 0.85), kick: i % 2 == 1 ? -0.9 : 0.9)
    }
    let bulbArt = Dictionary(uniqueKeysWithValues: colors.map { ($0, art.bulb($0)) })
    add(CGRect(x: -h - 10, y: s.height - 30, width: 2 * h + 20, height: 60)) { g in
      for (x, c) in bulbs { guard let y = wy(x), let y0 = wy(x - 1), let y1 = wy(x + 1) else { continue }; g.put(bulbArt[c]!, x, y - 0.6, rot: (y1 - y0) * 0.25 + sin(x) * 0.02, sc: bs) }
    }
    if let snowStrip { bend(snowStrip, sweep: true) }
    if let puffs { cornerPuffs(puffs) }
    sprite(art.holly, -h + 12, (edge(-h + 12) ?? s.height) + 3, rot: -0.12, sc: 0.85 * hollyScale)
    if holly2 { sprite(art.holly, h - 12, (edge(h - 12) ?? s.height) + 3, rot: 0.12, sc: 0.85 * hollyScale, flip: true) }
    // the lights' glow on everything (the snow's underside too); still at rest
    add(CGRect(x: -h - 40, y: s.height - 30, width: 2 * h + 80, height: 80)) { g in
      g.blend(.plusLighter)
      for (i, (x, c)) in bulbs.enumerated() {
        guard let y = wy(x) else { continue }
        let b = 0.78 + 0.22 * sin(Rand.hash(CGFloat(i) + 9) * 6), rgb = Art.col[c]!
        g.glow(rgb, x, y + 7.5 * bs, 22 * bs, 22 * bs, 0.62 * b); g.glow(rgb, x, y + 6 * bs, 58 * bs, 40 * bs, 0.1 * b); g.glow(Art.white, x, y + 8.5 * bs, 5 * bs, 6 * bs, 0.5 * b)
      }
    }
    for (i, (x, c)) in bulbs.enumerated() { if let y = wy(x) { light(Art.col[c]!, x, y + 7.5 * bs, 24 * bs, delay: Double(Rand.hash(CGFloat(i))) * 1.2) } }
    for i in 0..<6 {
      let x = (Rand.hash(CGFloat(i) * 3.1) - 0.5) * 2 * (h - 10)
      if let e = edge(x) { sparkle(x, e + 2.5 + Rand.hash(CGFloat(i) + 7) * 3, delay: Double(i) * 0.7, L: 4.5) }
    }
  }

  // MARK: 2 · Gold & green

  enum Garland { case full, none, corners }
  mutating func elegant(garland gm: Garland = .full, gk: CGFloat = 1, hang: [Int]? = nil, fairyEvery: Int? = nil, bowScale: CGFloat = 1, star: Bool = false) {
    let h = half, s = self.s
    warmBack(Art.col["gold"]!, dy: 8, a: 0.2)
    scene.snow = [art.flake((255, 220, 150))]
    let G1 = art.bauble(["#fff6d8", "#e8bd62", "#8f5f1c", "#2e1a04"], rgba(255, 220, 150, 0.9), 6.2)
    let G2 = art.bauble(["#fffaf0", "#d9c3a0", "#7a6446", "#2a2016"], rgba(255, 220, 150, 0.8), 4.6)
    let G3 = art.bauble(["#fff1c0", "#c9973f", "#6e4410", "#241302"], rgba(255, 210, 140, 0.9), 5.2)
    let GR = art.bauble(["#b9f0c4", "#1f7a42", "#0b3a1e", "#03140a"], rgba(255, 210, 140, 0.9), 4.4)
    let GS = art.bauble(["#fff6d8", "#e8bd62", "#8f5f1c", "#2e1a04"], rgba(255, 220, 150, 0.9), 2.8)
    let list: [(CGFloat, CGFloat, CGFloat, Sprite)] = [(-1, 10, 12, G1), (-1, 19, 4, G2), (-1, 3, 4, GR), (1, -11, 10, G3), (1, -20, 3, GR), (1, -3, 5, G2)]
    for (i, (side, dx, len, img)) in list.enumerated() where hang?.contains(i) ?? true {
      let x = side * h + dx; guard let e = edge(x) else { continue }
      hanging(img, x: x, ay: e + 4, len: len, thread: rgba(230, 200, 130, 0.9), kick: i % 2 == 1 ? -0.7 : 0.7)
    }
    if gm == .none {
      add(CGRect(x: -h, y: s.height - 20, width: 2 * h, height: 30)) { g in
        let p = P(); var x = -h + 2
        while x <= h - 2 { if let e = DecorGeometry.edgeY(s, x) { p.l(x, e + 2.2 + 1.2 * sin(x * 0.21)) }; x += 1.5 }
        g.stroke(p, rgba(214, 180, 110, 0.75), 0.45)
      }
    } else {
      let corner = { (x: CGFloat) -> CGFloat in 1 - sstep(26, 52, abs(abs(x) - (h - 6))) }
      bend(art.garland(57, k: gk), amt: gm == .corners ? corner : nil)
    }
    if gm == .full { for u: CGFloat in [-0.62, -0.3, 0.34, 0.68] { let x = u * h; if abs(x) > 20, let e = edge(x) { sprite(GS, x, e + 1.5 * gk) } } }
    let by = (edge(0) ?? s.height) + 3.5 * (gm == .full ? gk : 0.7)
    if star {
      let big = art.star(13, "#fff3c4", "#c08a2a")
      add(CGRect(x: -16, y: by - 3, width: 32, height: 34), motion: .swing(1.2), pivot: CGPoint(x: 0, y: by - 2)) { g in
        g.stroke(P().m(0, by - 2).l(0, by + 7), rgba(230, 200, 130, 0.9), 0.4)
        g.put(big, 0, by + 14.5, sc: 0.62)
        g.blend(.plusLighter); g.glow(Art.col["gold"]!, 0, by + 14.5, 40, 40, 0.35)
      }
    } else {
      sprite(art.holly, -15, by + 1, rot: 0.5, sc: 0.75); sprite(art.holly, 15, by + 1, rot: .pi - 0.5, sc: 0.75)
      sprite(art.bow, 0, by, sc: 1.08 * bowScale)
    }
    // warm fairy lights
    var fairy: [(CGFloat, CGFloat)] = []
    for i in 0..<120 {
      let fx = CGFloat(i - 60) * 6.2 + (Rand.hash(CGFloat(i)) - 0.5) * 3
      guard abs(fx) <= h - 3, abs(fx) >= 13, fairyEvery.map({ i % $0 == 0 }) ?? true, let e = edge(fx) else { continue }
      let dy = 1 + Rand.hash(CGFloat(i) + 50) * 5.5
      let y = gm == .none ? e + 2.2 + 1.2 * sin(fx * 0.21) : e + dy * gk - 1
      fairy.append((fx, y))
    }
    add(CGRect(x: -h - 20, y: s.height - 24, width: 2 * h + 40, height: 50)) { g in
      g.blend(.plusLighter)
      for (i, (x, y)) in fairy.enumerated() {
        let b = clamp(0.55 + 0.45 * pow(0.5 + 0.5 * sin(Rand.hash(CGFloat(i) + 90) * 6.3), 2), 0, 1.6)
        g.glow(Art.col["gold"]!, x, y, 12, 12, 0.5 * b); g.glow(Art.col["candle"]!, x, y, 3.2, 3.2, b)
        if i % 3 == 0 { g.glow(Art.col["warm"]!, x, y + 2, 40, 26, 0.06 * b) }
      }
    }
    for (i, (x, y)) in fairy.enumerated() where i % 2 == 0 { light(Art.col["candle"]!, x, y, 10, delay: Double(Rand.hash(CGFloat(i) + 3)) * 1.6) }
  }

  // MARK: 3 · Playful

  mutating func playful(strip: Strip?, puffs: CGFloat? = nil, caneDy: CGFloat = 0) {
    let h = half
    warmBack(dy: 10, a: 0.16)
    scene.snow = [art.crystal, art.flake((255, 204, 140))]
    if let strip { bend(strip, sweep: true) }
    if let puffs { cornerPuffs(puffs) }
    let cx = h - 10
    sprite(art.cane, cx, (edge(cx) ?? s.height) + 1 + caneDy, sc: 0.95, motion: .swing(0.8))
    hat()
    for i in 0..<5 {
      let x = (Rand.hash(CGFloat(i) * 5.3) - 0.5) * 2 * (h - 14)
      if let e = edge(x) { sparkle(x, e + 3 + Rand.hash(CGFloat(i) + 3) * 4, delay: Double(i) * 0.6) }
    }
  }

  /// The Santa hat on the island's top-left corner (over the menu bar beside the closed notch, as designed; click-through).
  mutating func hat() {
    let hs = HatSpot.scale, p = HatSpot.point(s, notch: notch)
    sprite(art.hat, p.x, p.y, sc: hs, group: .hat, overMenuBar: true)
    let tx = p.x + (6.5 - 40) * hs, ty = 30 * hs
    sprite(art.pom, tx, ty + 3, sc: 0.95, motion: .swing(1.6), pivot: CGPoint(x: tx + 3, y: ty - 4), group: .hat, overMenuBar: true)
  }

  // MARK: 4–9 · the cute directions

  mutating func cute() {
    warmBack(dy: 10, a: 0.15)
    scene.snow = [art.flake((255, 204, 140)), art.crystal]
  }

  mutating func sleigh() {
    cute()
    // Parked right of the island on a cloud, below the menu bar so it never covers status icons.
    var park = CGPoint(x: s.width / 2 - min(s.topRadius, s.width / 4) + 4, y: s.height + 4)
    park.y += MenuBarSafety.fit(CGRect(x: park.x, y: park.y - 22, width: 62, height: 24), menuBar: menuBar, half: s.width / 2).dy
    scene.sleighPark = park
    sprite(art.cloud, park.x + 31, park.y + 0.5, sc: 1.2, sh: 1, back: true, motion: .parked, group: .right)
    let team = Scenes.team(art, fly: false)
    add(CGRect(x: park.x - 2, y: park.y - 26, width: 66, height: 30), back: true, motion: .parked, group: .right) { g in g.save(); g.translate(park.x, park.y); team(g); g.restore() }
    bend(art.thinSnow(drips: false), sweep: true)
  }
  mutating func snowman() {
    cute()
    let sc: CGFloat = 1.15
    // Peeks round the island's right side; where that would be over the menu bar (the closed notch) he peeks from under it.
    var hx = half + 7.5, hy = max(19, s.height * 0.42)
    if MenuBarSafety.fit(CGRect(x: hx - 13, y: hy - 18, width: 30, height: 36), menuBar: menuBar, half: s.width / 2) != .zero {
      hx = half - 16; hy = s.height + 7
    }
    let head = art.snowHead, scarf = art.scarf, top = art.topHat, mitt = art.mitt
    add(CGRect(x: hx - 16, y: hy - 22, width: 32, height: 44), back: true, motion: .pop) { g in
      g.save(); g.translate(hx, hy); g.scale(sc, sc)
      g.put(head, 0, 0); g.put(scarf, -0.4, 7.2, rot: 0.06); g.put(top, 1.4, -6.2, rot: 0.28, sc: 0.95)
      g.restore()
    }
    let sx = hx + 5.2 * sc, sy = hy + 6 * sc
    add(CGRect(x: sx - 16, y: sy - 16, width: 32, height: 32), back: true, motion: .wave, pivot: CGPoint(x: sx, y: sy)) { g in
      g.save(); g.translate(sx, sy); g.scale(sc, sc); g.rotate(-1)
      g.stroke(P().m(0, 0).l(9, 0).m(5.6, 0).l(7.4, -1.8), hex("#5a3418"), 0.95, cap: .round)
      g.put(mitt, 10.2, 0, rot: 1.2, sc: 0.85); g.restore()
    }
    bend(art.thinSnow(drips: false), sweep: true)
    sprite(mitt, hx - 6.6, min(hy + 7, (edge(hx - 6.6) ?? s.height) + 1), rot: -1.75, sc: 0.95, sh: 1.2, motion: .pop)
  }

  mutating func elf() {
    cute()
    bend(art.thinSnow(drips: true), sweep: true)
    let x = -half * 0.5, y = (edge(x) ?? s.height) + 1.6
    sprite(art.elf, x, y, sc: 1.25, sh: 2.4, motion: .swing(2.2))
    sparkle(x + 4, y + 9, delay: 0.3, L: 4)
  }

  mutating func jumper() {
    cute()
    bend(art.knit)
    let ax = half - 18, ay = (edge(ax) ?? s.height) + 6.8, L: CGFloat = 15, yarn = art.yarn
    add(CGRect(x: ax - 14, y: ay - 2, width: 28, height: L + 18), motion: .swing(2), pivot: CGPoint(x: ax, y: ay - 1)) { g in
      g.stroke(P().m(ax, ay - 1).q(ax + 1.5, ay + L * 0.5, ax, ay + L - 2), hex("#c41a2e"), 0.6)
      g.putS(yarn, ax, ay + L, sc: 1.45, sh: 1.8)
    }
  }

  mutating func gingerbread() {
    cute()
    bend(art.icing)
    let h = half - 10, n = max(1, Int(2 * h / 24)), hook = -half + 12
    let kinds = [art.gumdrop(["#ff9a9a", "#e0142c", "#6a0010"]), art.mint, art.gumdrop(["#a8f5be", "#1fa04e", "#0a4020"]), art.mint,
                 art.gumdrop(["#fff2b0", "#f2b630", "#8a5a08"]), art.mint]
    var candies: [(CGFloat, CGFloat)] = []
    for i in 0...n {
      let x = -h + CGFloat(i) * (2 * h / CGFloat(n))
      guard abs(x - hook) > 6, let e = edge(x) else { continue }
      sprite(kinds[i % 6], x, e + 2.6, sc: 1.25, sh: 1); candies.append((x, e))
    }
    sprite(art.gingerMan, hook, (edge(hook) ?? s.height) + 2.6, rot: 0.18, sc: 1.35, sh: 2.2, motion: .swing(1.6))
    for (i, (x, e)) in candies.enumerated() { sparkle(x - 1, e + 1.2, delay: Double(i) * 0.05, L: 3.6) }
  }

  /// The present train between two snowy hills with stone portals (v5 B): laps while hovered, now and then by itself.
  mutating func train() {
    cute()
    bend(art.thinSnow(drips: false), sweep: true)
    let hw = half - 4, x0 = -hw, x1 = hw, sy = s.height + 31, aL = x0 + 11, aR = x1 - 11, sc: CGFloat = 1.22, tw = 54 * sc, base = sy - 0.4
    let s = self.s, pt = Art.portal
    // hangers and the shelf (split into halves), the dark tunnel mouths and the rail
    add(CGRect(x: x0 - 20, y: s.height - 14, width: x1 - x0 + 40, height: sy - s.height + 20)) { g in
      let p = P(); for x in [aL + 12, aR - 12] { p.m(x, (DecorGeometry.edgeY(s, x) ?? s.height) + 2).l(x, sy) }
      g.stroke(p, rgba(240, 205, 120, 0.8), 0.5, dash: [0.9, 0.7])
      g.save(); g.g.setShadow(offset: CGSize(width: 0, height: -0.8 * g.scale), blur: 2 * g.scale, color: rgba(0, 0, 0, 0.5))
      g.fill(P().rrect(x0 - 18, sy, x1 - x0 + 36, 2.6, 1), lin(0, sy, 0, sy + 2.6, hexStops([(0, "#b8743a"), (1, "#4a2008")]))); g.restore()
      g.fill(P().rect(x0 - 17, sy + 0.3, x1 - x0 + 34, 0.4), rgba(255, 255, 255, 0.12))
      for (ax, sg) in [(aL, CGFloat(-1)), (aR, 1)] {
        g.fill(Art.archPath(ax, base), rad(ax + sg * 4, base - 6, 1, ax, base - 6, 14, hexStops([(0, "#000000"), (1, "#1a1f2c")])))
      }
      g.stroke(P().m(aL - 6, sy - 0.5).l(aR + 6, sy - 0.5), rgba(230, 236, 245, 0.95), 0.7)
    }
    scene.pieces.append(Piece(rect: CGRect(x: aL, y: sy - 30, width: aR - aL, height: 40), kind: .train(TrainSpec(x0: aL, x1: aR, y: sy, park: -tw / 2, scale: sc)),
                              group: .centre))
    let hill = art.hill
    add(CGRect(x: aL - pt.cx - 3, y: base - 33, width: 46, height: 36)) { g in g.putS(hill, aL - pt.cx, base, sh: 1.6) }
    add(CGRect(x: aR - 43, y: base - 33, width: 46, height: 36)) { g in
      g.save(); g.translate(aR, 0); g.scale(-1, 1); g.putS(hill, -pt.cx, base, sh: 1.6); g.restore()
    }
    scene.centreBelow = true
    scene.accent = (232, 50, 74)
  }

  // MARK: A · Christmas Complete

  enum Hanger { case tree, bells, star, gift }
  mutating func complete(statusLeft: CGFloat?) {
    let h = half, s = self.s
    warmBack(Art.col["gold"]!, dy: 8, a: 0.16)
    scene.snow = [art.flake((255, 220, 150)), art.crystal]
    scene.accent = (233, 199, 123)
    bend(art.thinSnow(drips: true), sweep: true)
    bend(art.garland(57, k: 0.8), amt: { x in 1 - sstep(12, 28, abs(abs(x) - (h - 4))) })   // pine sprigs at the corners, no bow
    let wy = { (x: CGFloat) -> CGFloat in (DecorGeometry.edgeY(s, x) ?? s.height) + 5.2 + 0.9 * sin(x * 0.19) }
    add(CGRect(x: -h, y: s.height - 24, width: 2 * h, height: 36)) { g in   // the fine gold wire
      let p = P(); var x = -h + 5
      while x <= h - 5 { p.l(x, wy(x)); x += 1.5 }
      g.stroke(p, rgba(214, 180, 110, 0.8), 0.45)
    }
    let tree = art.tree, bell = art.bell, star = art.star(13, "#fff3c4", "#c08a2a"), body = art.giftBody, lid = art.giftLid
    let hang: [(u: CGFloat, len: CGFloat, k: Hanger, from: CGPoint?, d: Double)] = [
      (-0.8, 4, .tree, nil, 0), (-0.45, 9, .bells, CGPoint(x: -440, y: 84), 0), (0, 12, .star, CGPoint(x: 460, y: 70), 0.45),
      (0.45, 7, .gift, CGPoint(x: 460, y: 128), 0.9), (0.8, 4, .tree, nil, 0)]
    for (i, o) in hang.enumerated() {
      let x = o.u * (h - 9), y = wy(x), ey = y + o.len
      var piece = Piece(rect: CGRect(x: x - 13, y: y - 1, width: 26, height: o.len + 24).integral, kind: .paint({ g in
        g.stroke(P().m(x, y).l(x, ey), rgba(235, 205, 135, 0.9), 0.4)
        switch o.k {
        case .tree: g.put(tree, x, ey + 18 * 0.44 - 0.4, sc: 0.44)
        case .star: g.put(star, x, ey + 7, sc: 0.52); g.save(); g.blend(.plusLighter); g.glow(Art.col["gold"]!, x, ey + 7, 30, 30, 0.32); g.restore()
        case .bells: g.put(bell, x - 2.2, ey + 0.2, rot: 0.2, sc: 0.56); g.put(bell, x + 2.3, ey + 0.6, rot: -0.18, sc: 0.56)
        case .gift: g.put(body, x, ey + 3.3, sc: 0.44); g.put(lid, x, ey + 3.7, rot: -0.06, sc: 0.44)
        }
      }), motion: .swing(i % 2 == 1 ? -0.9 : 0.9), pivot: CGPoint(x: x, y: y))
      piece.from = o.from; piece.delay = o.d
      scene.pieces.append(piece)
      if o.k == .bells || o.k == .star { sparkle(x + 1.5, ey + 3, delay: Double(i) * 0.4, L: 4) }   // the bells and the star glint
    }
    let crystal = art.crystal
    for (u, r, from, d) in [(-0.2, 0.3, CGPoint(x: -440, y: 62), 0.2), (0.22, -0.4, CGPoint(x: 460, y: 58), 0.65), (-0.64, 0.9, CGPoint(x: -440, y: 110), 1.1)]
      as [(CGFloat, CGFloat, CGPoint, Double)] {
      let x = u * (h - 9), y = (DecorGeometry.edgeY(s, x) ?? s.height) + 2.2
      var piece = Piece(rect: CGRect(x: x - 9, y: y - 9, width: 18, height: 18), kind: .paint({ g in
        g.put(crystal, x, y, rot: r, sc: 0.55); g.save(); g.blend(.plusLighter); g.glow(Art.col["cool"]!, x, y, 14, 14, 0.22); g.restore()
      }))
      piece.from = from; piece.delay = d
      scene.pieces.append(piece)
    }
    // warm fairy lights on the wire
    var fairy: [(CGFloat, CGFloat, CGFloat)] = []
    var x = -h + 8, i = 0
    while x < h - 7 {
      let b = clamp(0.58 + 0.42 * pow(0.5 + 0.5 * sin(Rand.hash(CGFloat(i) + 9) * 6.3), 2), 0, 1.6)
      fairy.append((x, wy(x), b)); x += 6.2; i += 1
    }
    add(CGRect(x: -h - 20, y: s.height - 20, width: 2 * h + 40, height: 46)) { g in
      g.blend(.plusLighter)
      for (i, (x, y, b)) in fairy.enumerated() {
        g.glow(Art.col["gold"]!, x, y, 12, 12, 0.5 * b); g.glow(Art.col["candle"]!, x, y, 3.2, 3.2, b)
        if i % 3 == 0 { g.glow(Art.col["warm"]!, x, y + 2, 40, 26, 0.06 * b) }
      }
    }
    for (i, (x, y, _)) in fairy.enumerated() where i % 2 == 0 { light(Art.col["candle"]!, x, y, 10, delay: Double(Rand.hash(CGFloat(i) + 3)) * 1.6) }
    hat()
    // Santa's sleigh, parked right beside the island (in the menu bar only when the measured gap fits)
    let spot = SleighPark.spot(s, menuBar: menuBar, statusLeft: statusLeft, notch: notch), park = spot.point, k = SleighPark.scale
    scene.sleighPark = park; scene.flight = .loop
    sprite(art.cloud, park.x + 31 * k, park.y + 0.5, sc: 1.05, sh: 1, back: true, motion: .cloud, group: .park)
    let team = Scenes.team(art, fly: false, santa: true, arm: false), arm = art.santaArm
    add(CGRect(x: park.x - 2, y: park.y - 28 * k, width: 66 * k, height: 31 * k), back: true, motion: .parked, group: .park,
        overMenuBar: spot.inMenuBar) { g in g.save(); g.translate(park.x, park.y); g.scale(k, k); team(g); g.restore() }
    let sh = CGPoint(x: park.x + Art.santaShoulder.x * k, y: park.y + (Art.santaShoulder.y - 17.2) * k)
    add(CGRect(x: sh.x - 8, y: sh.y - 8, width: 16, height: 16), back: true, motion: .santa, pivot: sh, group: .park, overMenuBar: spot.inMenuBar) { g in
      g.put(arm, sh.x, sh.y, rot: 0.55, sc: k)
    }
    for (j, bx) in Scenes.bellsX.enumerated() where j % 2 == 0 {
      sparkle(park.x + bx * k, park.y - 4 * k, delay: Double(j) * 0.3, L: 3.6, c: (255, 230, 170), group: .park, overMenuBar: spot.inMenuBar)
    }
    for i in 0..<4 {
      let x = (Rand.hash(CGFloat(i) * 5.3) - 0.5) * 2 * (h - 14)
      if let e = edge(x) { sparkle(x, e + 2 + Rand.hash(CGFloat(i) + 3) * 2, delay: Double(i) * 0.5, L: 4.5) }
    }
  }

  // MARK: C · everyday

  /// Points round the island's sides, lower corners and bottom: position, outward normal and arc length from the
  /// bottom centre (the design's `rim`).
  func rim(_ step: CGFloat) -> [(x: CGFloat, y: CGFloat, nx: CGFloat, ny: CGFloat, u: CGFloat)] {
    let t = min(s.topRadius, s.width / 4), half = s.width / 2 - t, b = max(0.01, min(s.bottomRadius, s.height - t)), flat = half - b, side = s.height - b
    var out: [(x: CGFloat, y: CGFloat, nx: CGFloat, ny: CGFloat, u: CGFloat)] = []
    for sg: CGFloat in [-1, 1] {
      var y = t + 2; while y < side { out.append((sg * half, y, sg, 0, sg * (flat + b * .pi / 2 + side - y))); y += step }
      let n = Int((b * .pi / 2 / step).rounded(.up))
      for i in 0...n { let a = .pi / 2 * CGFloat(i) / CGFloat(n); out.append((sg * (flat + b * sin(a)), s.height - b + b * cos(a), sg * sin(a), cos(a), sg * (flat + b * a))) }
    }
    var x = -flat; while x <= flat { out.append((x, s.height, 0, 1, x)); x += step }
    return out
  }

  /// C1 · Aurora: soft curtains of light from under the island, coloured by the album that is playing.
  mutating func aurora() {
    let s = self.s, pts = rim(2.4), k: CGFloat = 0.55
    var p = Piece(rect: CGRect(x: -s.width / 2 - 70, y: 0, width: s.width + 140, height: s.height + 72), kind: .paint({ g in
      g.blend(.plusLighter)
      g.glow(Art.white, 0, s.height + 6, s.width * 1.1 + 110, 70 + s.height * 0.25, 0.34 * k)
      for q in pts {
        let n = Rand.fbm(q.u * 0.045 + 3), n2 = Rand.noise(q.u * 0.23 + 11)
        var L = (14 + 34 * n) * (0.6 + 0.4 * k), a = (0.26 + 0.4 * n) * k
        if q.ny < 0.2 { L *= 0.5; a *= 0.45 * sstep(6, 30, q.y) }   // sides stay quiet and fade out beside the menu bar
        if q.ny < 0.95 { L *= 0.55 + 0.45 * q.ny }
        let ang = atan2(-q.nx, q.ny)
        g.save(); g.translate(q.x + q.nx * L * 0.42, q.y + q.ny * L * 0.42); g.rotate(ang); g.glow(Art.white, 0, 0, 8 + 14 * (1 - q.ny), L * 1.5, a); g.restore()
        if q.ny > 0.6 && n2 > 0.55 {
          g.save(); g.translate(q.x + q.nx * L * 0.5, q.y + q.ny * L * 0.5); g.rotate(ang); g.glow(Art.white, 0, 0, 2, L * 1.4, min(1, a * 2.4 * (n2 - 0.55) / 0.45)); g.restore()
        }
      }
    }), back: true)
    p.lowRes = true; p.tint = .palette
    scene.pieces.append(p)
    scene.rim = .aurora
  }

  /// C2 · Graphite: a soft shadow that lifts the island off the desktop; the hairline rim is drawn by Decor.
  mutating func graphite() {
    let s = self.s
    var p = Piece(rect: CGRect(x: -s.width / 2 - 26, y: 0, width: s.width + 52, height: s.height + 30), kind: .paint({ g in
      g.blur = 7
      let r = CGRect(x: -s.width / 2 - 2, y: 2.5, width: s.width + 4, height: s.height)
      let path = P(); path.p.addPath(islandPath(in: r, top: s.topRadius, bottom: s.bottomRadius + 2), transform: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: r.minY + r.maxY))
      g.fill(path, rgba(0, 0, 0, 0.55))
      g.blur = 0
    }), back: true)
    p.lowRes = true
    scene.pieces.append(p)
    scene.rim = .graphite
  }

  /// C3 · Dot glyph: a fine dot-matrix skirt under the island. The bright dots show through the pointer's lens and the waves.
  mutating func dotGlyph() {
    typealias Dot = (x: CGFloat, y: CGFloat, r: CGFloat, a: CGFloat)
    var faint: [Dot] = [], bright: [Dot] = [], firstRow: [CGPoint] = []
    for q in rim(3.6) where q.ny >= 0.3 {
      for j in 0..<3 {
        let d = 4.6 + CGFloat(j) * 3.4, x = q.x + q.nx * d, y = q.y + q.ny * d
        let a: CGFloat = 0.16 + 0.1 * exp(-q.u * q.u / 5000) - CGFloat(j) * 0.03
        faint.append((x, y, 0.48, a)); bright.append((x, y, 1.25, 1))
        if j == 0 { firstRow.append(CGPoint(x: x, y: y)) }
      }
    }
    let r = CGRect(x: -s.width / 2 - 20, y: s.height - 30, width: s.width + 40, height: 46)
    add(r) { g in Art.dots(g, faint, (255, 255, 255)) }
    var p = Piece(rect: r, kind: .paint({ g in
      Art.dots(g, bright, (255, 255, 255))
      g.blend(.plusLighter); for d in firstRow { g.glow(Art.white, d.x, d.y, 9, 9, 0.35) }
    }))
    p.lens = true; p.tint = .primary
    scene.pieces.append(p)
    scene.rim = .dots
  }
}

extension P {
  /// The upper half of an ellipse (a tunnel mouth).
  @discardableResult func ellipseTop(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> P {
    p.addArc(center: .zero, radius: 1, startAngle: .pi, endAngle: 0, clockwise: false, transform: CGAffineTransform(translationX: x, y: y).scaledBy(x: rx, y: ry))
    p.closeSubpath(); return self
  }
}

// MARK: Themed open-state pieces (music bar colour, artwork when a song has none, the timer-done icon)

extension Scenes {
  /// The colour the open island's music bar, glow and artist line take while a festive look is on.
  static func accent(_ t: ThemeChoice) -> RGB? {
    guard case .christmas(let look) = t else { return nil }
    switch look {
    case .train: return (232, 50, 74)
    case .complete, .c2, .c2a, .c2b, .c2c, .sleigh: return (233, 199, 123)
    default: return (240, 84, 84)
    }
  }
  /// The timer-done pop-up's symbol: a little tree (or the engine for the train).
  static func doneSymbol(_ t: ThemeChoice) -> String? {
    guard case .christmas(let look) = t else { return nil }
    return look == .train ? "train.side.front.car" : "tree.fill"
  }
  /// A small festive picture for songs without artwork: the sleigh crossing the moon (or the train in the snow).
  static func artwork(_ t: ThemeChoice, art: Art) -> CGImage? {
    guard case .christmas(let look) = t else { return nil }
    let g = Pen(100, 100, scale: 2)
    if look == .train {
      g.fill(P().rect(0, 0, 100, 100), lin(0, 0, 0, 100, hexStops([(0, "#0b1a3a"), (0.7, "#1f3a6a"), (1, "#2c4a80")])))
      g.save(); g.blend(.plusLighter)
      g.glow(Art.col["warm"]!, 20, 26, 24, 24, 0.2); g.glow(Art.col["red"]!, 80, 20, 18, 18, 0.16); g.glow(Art.col["green"]!, 60, 40, 14, 14, 0.14)
      g.restore()
      g.fill(P().rect(0, 74, 100, 26), lin(0, 72, 0, 100, hexStops([(0, "#eef4fb"), (1, "#a9bcd8")])))
      g.fill(P().rect(0, 72.4, 100, 1.6), hex("#6a3a1a"))
      g.save(); g.translate(18, 72.4); g.scale(1.45, 1.45); Decor.drawTrain(g, art, wheels: true); g.restore()
      g.save(); g.translate(100, 0); g.scale(-1, 1); g.put(art.hill, -14, 74, sc: 1.5); g.restore()
      return g.image
    }
    g.fill(P().rect(0, 0, 100, 100), lin(0, 0, 0, 100, hexStops([(0, "#071026"), (0.6, "#17295a"), (1, "#2c4a80")])))
    Rand.seed = 5
    Art.dots(g, (0..<40).map { _ in (x: Rand.next() * 100, y: Rand.next() * 70, r: 0.25 + Rand.next() * 0.6, a: 0.3 + Rand.next() * 0.6) }, (255, 248, 230))
    g.save(); g.blend(.plusLighter); g.glow(Art.col["candle"]!, 62, 40, 110, 110, 0.4); g.restore()
    g.fill(P().circle(62, 40, 23), rad(56, 34, 2, 62, 40, 24, hexStops([(0, "#fffbea"), (0.7, "#f6e2ae"), (1, "#d9b870")])))
    for (u, v, r) in [(54, 34, 4), (70, 48, 5), (66, 30, 2.6), (56, 50, 2.2)] as [(CGFloat, CGFloat, CGFloat)] { g.fill(P().circle(u, v, r), rgba(190, 160, 100, 0.25)) }
    g.fill(P().m(0, 86).q(30, 72, 60, 84).q(80, 90, 100, 80).l(100, 100).l(0, 100).close(), lin(0, 78, 0, 100, hexStops([(0, "#e8f0fb"), (1, "#9fb4d2")])))
    g.save(); g.g.beginTransparencyLayer(auxiliaryInfo: nil)
    g.translate(14, 56); g.rotate(-0.16); g.scale(1.15, 1.15); team(art, fly: true, santa: true)(g)
    g.blend(.sourceIn); g.fill(P().rect(-200, -200, 400, 400), hex("#0a1430"))
    g.g.endTransparencyLayer(); g.restore()
    return g.image
  }
}
