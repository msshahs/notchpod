import AppKit
import NotchpodCore
import SwiftUI

#if DEBUG
// Website art, rendered by the app itself (never a lookalike): `--snapshots dir --web` writes the hero's pieces
// (each state's content on transparent, Christmas Complete's layers per shape, the sleigh's swoop) and hero.json;
// `--snapshots dir --webloops` writes one MP4 loop per feature into dir/web-loops. Neutral fixtures only.
extension Snapshot {
  @MainActor static func web(to dir: URL) {
    let out = dir.appendingPathComponent("hero")
    try? FileManager.default.removeItem(at: out)
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let m = DemoData.model, S: CGFloat = 3   // 3×: the hero shows the island larger than life on Retina
    neutralFixtures(m)
    func write(_ rep: NSBitmapImageRep, _ name: String) { try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png")) }
    // Small pieces go into one atlas (one request on the page); shared sprites are stored once.
    var atlas: [(name: String, img: CGImage)] = [], seen: [ObjectIdentifier: String] = [:]
    func save(_ img: CGImage, _ name: String) -> String {
      if let n = seen[ObjectIdentifier(img)] { return n }
      seen[ObjectIdentifier(img)] = name; atlas.append((name, img)); return name
    }
    func grab<V: View>(_ name: String, _ size: CGSize, _ v: V, file: Bool = false) -> [String: Any] {
      let view = v.frame(width: size.width, height: size.height, alignment: .top).foregroundStyle(.white)
        .environment(\.demoClock, 1.3).environment(\.islandOpen, false)
      let rep = bitmap(view, size: size, dark: true, scale: S)
      if file { write(rep, name) } else { _ = save(rep.cgImage!, name) }
      return ["src": name, "w": size.width, "h": size.height]
    }
    func shapeDict(_ s: ShapeSize) -> [String: Any] { ["w": s.width, "h": s.height, "t": s.topRadius, "b": s.bottomRadius] }
    func hexOf(_ c: NSColor?) -> String {
      guard let c = c?.usingColorSpace(.sRGB) else { return "#F4B860" }
      return String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }
    let base = stageLayout([.music])
    var j: [String: Any] = ["core": ["w": base.core.width, "h": base.core.height], "menuBar": 32]

    // Open layouts, plus the standard one again in Christmas Complete's gold accent.
    var opens: [String: Any] = [:]
    let layouts: [(String, [WidgetKind])] = [("a", [.music, .calendar]), ("b", [.agents, .notes]), ("c", [.clipboard, .calendar])]
    for (name, w) in layouts {
      let l = stageLayout(w), s = l.shape(.open)
      var d = grab("open-\(name)", CGSize(width: s.width, height: s.height), OpenView(model: demoIsland(l), app: m, actions: Actions(), widgets: w, size: .standard), file: true)
      d["shape"] = shapeDict(s); opens[name] = d
    }
    let gold = Scenes.accent(.christmas(.complete)).map { NSColor(srgbRed: $0.0 / 255, green: $0.1 / 255, blue: $0.2 / 255, alpha: 1) }
    m.themeAccent = gold
    do {
      let l = stageLayout(layouts[0].1), s = l.shape(.open)
      var d = grab("open-a-xmas", CGSize(width: s.width, height: s.height), OpenView(model: demoIsland(l), app: m, actions: Actions(), widgets: layouts[0].1, size: .standard), file: true)
      d["shape"] = shapeDict(s); opens["axmas"] = d
    }
    m.themeAccent = nil
    j["open"] = opens

    // Live activities: the music one without its bars (the page draws them with the app's own Core Animation timing).
    var compacts: [String: Any] = [:]
    do {
      let side = IslandLayout.compactWing, s = base.compactShape(side: side)
      var d = grab("compact-music", CGSize(width: s.width, height: s.height), HStack(spacing: 0) {
        LiveGlyph(kind: .music, app: m).frame(width: side - CompactContent.outer - CompactContent.inner, alignment: .leading)
          .padding(.leading, CompactContent.outer).padding(.trailing, CompactContent.inner)
        Spacer(minLength: 0)
      }.frame(height: base.core.height))
      d["side"] = side; d["bars"] = hexOf(m.artworkTint); d["barsXmas"] = hexOf(gold); compacts["music"] = d
    }
    m.stopwatch = Stopwatch(); m.stopwatch.start(now: Date().addingTimeInterval(-754)); m.tick = Date()
    for (name, c) in [("calendar", AppModel.Compact.calendar), ("agent", .agent), ("download", .download)] {
      let im = demoIsland(base, compact: c, app: m), s = base.compactShape(side: im.compactSide)
      var d = grab("compact-\(name)", CGSize(width: s.width, height: s.height), CompactContent(model: im, app: m))
      d["side"] = im.compactSide; compacts[name] = d
    }
    do {
      let im = demoIsland(base, compact: .music); im.lastBubble = .stopwatch
      compacts["bubble"] = grab("bubble-stopwatch", CGSize(width: base.core.height, height: base.core.height), BubbleContent(model: im, app: m))
    }
    j["compact"] = compacts

    // Pop-ups (the ring of an accessory drawn full: a still has no time).
    var wings: [String: Any] = [:]
    let list: [(String, Wing)] = [
      ("volume", VolumeReading.wing(from: .init(scalar: 0.4, muted: false), to: .init(scalar: 0.56, muted: false))!),
      ("airpods", bluetoothWing(name: "AirPods Pro", kind: .headphones, connected: true, vendorID: AppleAudio.vendor, productID: 0x2024)),
      ("charging", PowerSnapshot.wing(from: .init(onAC: false, charging: false, charged: false, percent: 64), to: .init(onAC: true, charging: true, charged: false, percent: 64))!),
      ("focus", focusWing(on: true)),
      ("unlock", unlockWing),
      ("mouse", { var w = AccessoryBattery.wing(name: "Magic Mouse", kind: .magicMouse, percent: 82, connected: true); w.ringFrom = w.level; return w }()),
      ("approve", Wing(symbol: DemoData.agent.symbol, label: "checkout", value: "Approve?", tint: .orange)),
      ("capture", CaptureState.wing(from: .idle, to: CaptureState(mic: true, app: "Video call"))!),
    ]
    for (name, w) in list {
      let side = WingView.side(for: w), s = base.wingShape(side: side)
      var d = grab("wing-\(name)", CGSize(width: s.width, height: s.height), WingView(wing: w, coreWidth: base.core.width, height: base.core.height))
      d["side"] = side; d["label"] = "\(w.label), \(w.value)"; wings[name] = d
    }
    j["wing"] = wings

    // Christmas Complete: its layers for the closed notch and the open standard island, the flying team and its swoop.
    let art = Art(scale: S), closed = base.shape(.closed), statusLeft: CGFloat = 520
    let openA = stageLayout(layouts[0].1).shape(.open)
    j["xmas"] = ["closed": webDecor(.christmas(.complete), closed, statusLeft: statusLeft, art: art, scale: S, name: "x-closed", save: save),
                 "open": webDecor(.christmas(.complete), openA, statusLeft: statusLeft, art: art, scale: S, name: "x-open", save: save)]
    let r = CGRect(x: -2, y: -27, width: 66, height: 31), pen = Pen(r.width, r.height, scale: S, origin: r.origin)
    Scenes.team(art, fly: true, santa: true)(pen)
    _ = save(pen.image, "team")
    let flake = art.flake((255, 220, 150)); _ = save(flake.image, "flake")
    let park = SleighPark.spot(closed, menuBar: 32, statusLeft: statusLeft)
    let f = Decor.swoop(s: closed, park: park.point, under: !park.inMenuBar, present: false)
    func r1(_ v: CGFloat) -> Double { (Double(v) * 10).rounded() / 10 }
    j["sleigh"] = ["team": ["src": "team", "x": r.minX, "y": r.minY, "w": r.width, "h": r.height], "flake": ["src": "flake", "w": flake.size.width, "h": flake.size.height],
                   "duration": f.duration, "pos": f.pos.map { [r1($0.x), r1($0.y)] }, "rot": f.rot.map { ($0 * 1000).rounded() / 1000 },
                   "sc": f.sc.map { ($0 * 1000).rounded() / 1000 }, "statusLeft": statusLeft]
    // Shelf-pack the atlas (2× pixels, 2 px apart).
    var x = 0, y = 0, row = 0, rects: [String: [Int]] = [:]
    let W = max(2048, atlas.map(\.img.width).max()! + 2)
    for a in atlas.sorted(by: { $0.img.height > $1.img.height }) {
      if x + a.img.width > W { x = 0; y += row + 2; row = 0 }
      rects[a.name] = [x, y, a.img.width, a.img.height]; x += a.img.width + 2; row = max(row, a.img.height)
    }
    let ctx = CGContext(data: nil, width: W, height: y + row, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    for a in atlas { let r = rects[a.name]!; ctx.draw(a.img, in: CGRect(x: r[0], y: y + row - r[1] - r[3], width: r[2], height: r[3])) }
    write(NSBitmapImageRep(cgImage: ctx.makeImage()!), "atlas")
    j["atlas"] = rects; j["atlasSize"] = [W, y + row]
    if let data = try? JSONSerialization.data(withJSONObject: j, options: [.sortedKeys]) { try? data.write(to: out.appendingPathComponent("hero.json")) }
    print("website hero art written to \(out.path)")
  }

  /// One look's layers for shape `s`, exactly as `Decor.rebuild` groups and stacks them: per group (left, right, centre,
  /// hat, park) and side (behind the island / in front), still pieces baked into pictures, moving pieces on their own
  /// with their motion and pivot. Island-local points (x from the centre, y down from the top).
  @MainActor static func webDecor(_ theme: ThemeChoice, _ s: ShapeSize, statusLeft: CGFloat?, art: Art, scale: CGFloat, name: String,
                                  save: (CGImage, String) -> String) -> [String: Any] {
    let menuBar: CGFloat = 32, S = scale
    let sc = Scenes.build(theme, shape: s, menuBar: menuBar, art: art, statusLeft: statusLeft)
    let bounds = CGRect(x: -s.width / 2 - 330, y: 0, width: s.width + 660, height: s.height + 140)
    var out: [String: [[String: Any]]] = [:], batches: [String: [Piece]] = [:], n = 0
    func key(_ g: DecorGroup, _ back: Bool) -> String { "\(g)\(back ? "Back" : "Front")" }
    func groupOf(_ p: Piece) -> DecorGroup? {
      if let g = p.group { return g }
      if p.rect.maxX <= 1 { return .left }
      if p.rect.minX >= -1 { return .right }
      return p.rect.width > 120 ? nil : .centre
    }
    func picture(_ r: CGRect, _ ps: [Piece], scale: CGFloat? = nil) -> CGImage {
      let pen = Pen(r.width, r.height, scale: scale ?? S, origin: r.origin)
      let outside = P(); outside.p.addRect(r.insetBy(dx: -1, dy: -1))   // nothing inside the island, as `Decor.picture`
      outside.p.addPath(islandPath(in: CGRect(x: -s.width / 2, y: 0, width: s.width, height: s.height), top: s.topRadius, bottom: s.bottomRadius),
                        transform: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: s.height))
      pen.clip(outside, evenOdd: true)
      for p in ps {
        guard case .paint(let draw) = p.kind else { continue }
        pen.save(); pen.clip(P().rect(p.rect.minX, p.rect.minY, p.rect.width, p.rect.height)); draw(pen); pen.restore(); pen.blur = 0
      }
      return pen.image
    }
    func emit(_ g: DecorGroup, _ back: Bool, _ img: CGImage, _ r: CGRect, _ extra: [String: Any] = [:]) {
      n += 1; let file = save(img, "\(name)-\(n)")
      var d: [String: Any] = ["src": file, "x": r.minX, "y": r.minY, "w": r.width, "h": r.height]
      d.merge(extra) { $1 }
      out[key(g, back), default: []].append(d)
    }
    func flush(_ g: DecorGroup, _ back: Bool) {
      guard let batch = batches.removeValue(forKey: key(g, back)), let first = batch.first else { return }
      let r = batch.dropFirst().reduce(first.rect) { $0.union($1.rect) }.intersection(bounds).integral
      if !r.isEmpty { emit(g, back, picture(r, batch), r) }
    }
    func motion(_ p: Piece) -> [String: Any] {
      var d: [String: Any] = ["px": p.pivot.x, "py": p.pivot.y]
      switch p.motion {
      case .still: d["m"] = "still"
      case .swing(let v): d["m"] = "swing"; d["v"] = v
      case .wave: d["m"] = "wave"
      case .pop: d["m"] = "pop"
      case .sparkle(let t): d["m"] = "sparkle"; d["d"] = t
      case .light(let t): d["m"] = "light"; d["d"] = t
      case .parked: d["m"] = "parked"
      case .cloud: d["m"] = "cloud"
      case .santa: d["m"] = "santa"
      case .sweep: d["m"] = "sweep"
      }
      if let f = p.from { d["fx"] = f.x; d["fy"] = f.y; d["fd"] = p.delay }
      return d
    }
    let m = DecorGroup.overlap
    for p in sc.pieces {
      var targets: [(DecorGroup, Piece)] = []
      if let g = groupOf(p) { targets = [(g, p)] }
      else if case .paint = p.kind {
        for (half, clip) in [(DecorGroup.left, CGRect(x: -1e4, y: -1e4, width: 1e4 + m, height: 2e4)), (.right, CGRect(x: -m, y: -1e4, width: 1e4 + m, height: 2e4))] {
          var q = p; q.rect = p.rect.intersection(clip).intersection(bounds).integral; q.group = half
          if !q.rect.isEmpty { targets.append((half, q)) }
        }
      } else { targets = [(.centre, p)] }
      for (g, q) in targets {
        if case .paint = q.kind, !q.layered, !q.lowRes { batches[key(g, q.back), default: []].append(q); continue }
        flush(g, q.back)
        switch q.kind {
        case .glow(let c, let a):   // clipped at the menu-bar line, as `Decor.glowLayer`
          let r = q.rect.intersection(CGRect(x: -1e4, y: menuBar, width: 2e4, height: 1e4)).integral
          guard !r.isEmpty else { continue }
          let pen = Pen(r.width, r.height, scale: 1, origin: r.origin)
          pen.glow(c, q.rect.midX, q.rect.midY, q.rect.width, q.rect.height, a)
          emit(g, q.back, pen.image, r)
        case .paint:
          if let sp = q.shared { emit(g, q.back, sp.image, q.rect, motion(q)) }
          else { let r = q.rect.intersection(bounds).integral; emit(g, q.back, picture(r, [q], scale: q.lowRes ? 1 : S), r, motion(q)) }
        case .train: continue
        }
      }
    }
    for g in DecorGroup.allCases { flush(g, true); flush(g, false) }
    let park = SleighPark.spot(s, menuBar: menuBar, statusLeft: statusLeft)
    return ["shape": ["w": s.width, "h": s.height, "t": s.topRadius, "b": s.bottomRadius], "layers": out,
            "park": ["x": park.point.x, "y": park.point.y, "menuBar": park.inMenuBar], "hat": HatSpot.visible(s)]
  }
}
#endif
