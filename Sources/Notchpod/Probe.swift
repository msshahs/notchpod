import AppKit
import NotchpodCore
import SwiftUI

/// Debug probe (debug builds only: `swift build`; nothing of it is in release / App Store builds). Measures the layout on the real screen instead of in
/// offscreen renders, which once said the gaps were fine while the live island had none.
/// - `-layoutProbe YES`: opens the island by itself for several widget sets, logs the shell's drawn edges, each card's
///   drawn frame (screen points) and the outer / inner / top / bottom gaps, the hover swell's growth per side, and
///   writes a PNG of our own panel (CGWindowListCreateImage of our window id only; no screen recording).
/// - `-probeSettings YES`: shows Settings by itself, walks every page at the minimum and a larger window size, light
///   and dark, logs sidebar / detail / content frames and every view that runs past its container, and writes PNGs.
/// Results: `scripts/show-log.sh` (lines start with "probe") and PNGs in the app container's tmp folder.
#if DEBUG
@MainActor enum Probe {
  static let island = UserDefaults.standard.bool(forKey: "layoutProbe")
  static let settings = UserDefaults.standard.bool(forKey: "probeSettings")
  static var enabled: Bool { island || settings }
  /// Drawn frames reported by SwiftUI (`.probeFrame`), in their window's coordinates (y-up).
  static var frames: [String: (window: Int, rect: CGRect)] = [:]

  static func note(_ s: String) { log.info("probe \(s, privacy: .public)") }
  static func r(_ c: CGRect) -> String { String(format: "x=%.1f y=%.1f w=%.1f h=%.1f", c.minX, c.minY, c.width, c.height) }

  /// Our own window only, by id (allowed without Screen Recording). The API is marked obsolete in the SDK, so it is
  /// looked up at run time; debug use only.
  static func capture(_ w: NSWindow, _ name: String) {
    typealias Create = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { note("capture \(name): no symbol"); return }
    let create = unsafeBitCast(sym, to: Create.self)
    // kCGWindowListOptionIncludingWindow, kCGWindowImageBoundsIgnoreFraming | kCGWindowImageBestResolution
    guard let img = create(.null, 1 << 3, UInt32(w.windowNumber), 1 | 1 << 3)?.takeRetainedValue(),
          let png = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) else { note("capture \(name): failed"); return }
    let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("probe-\(name).png")
    try? png.write(to: url)
    note("png \(name) \(img.width)x\(img.height) \(url.path)")
  }

  /// Every view (AppKit) that runs past its superview, and scroll views whose document is wider than the visible area.
  static func overflow(in root: NSView) -> [String] {
    var out: [String] = []
    func walk(_ v: NSView) {
      for s in v.subviews where !s.isHidden && s.alphaValue > 0 {
        // 3 pt: text fields draw their focus ring a little outside themselves on purpose.
        let f = s.frame, b = v.bounds.insetBy(dx: -3, dy: -3)
        // Not a clip: a scroll view's document (meant to be taller), AppKit's focus-ring views, a scaled layer (the
        // previews draw the full-size island scaled down) or a parent that clips its children on purpose.
        let scaled = s.layer.map { !CATransform3DIsIdentity($0.transform) || !CATransform3DIsIdentity($0.superlayer?.sublayerTransform ?? CATransform3DIdentity) } ?? false
        let benign = v is NSClipView || "\(type(of: s))".contains("Focus") || "\(type(of: v))".contains("TextField") || scaled
          || v.layer?.masksToBounds == true
        if f.minX < b.minX || f.maxX > b.maxX || f.minY < b.minY || f.maxY > b.maxY, !benign {
          out.append("\(type(of: s)) \(r(f)) in \(type(of: v)) \(r(b))")
        }
        if let sv = s as? NSScrollView, let d = sv.documentView, d.frame.width > sv.contentView.bounds.width + 0.5 {
          out.append("hscroll \(type(of: d)) w=\(d.frame.width) visible=\(sv.contentView.bounds.width)")
        }
        if !scaled { walk(s) }   // inside a scaled-down preview, sizes are in the preview's own (full-size) space
      }
    }
    walk(root)
    return out
  }
}

/// An empty AppKit view behind the SwiftUI view: its frame in the window is exactly the view's drawn frame.
private struct ProbeReader: NSViewRepresentable {
  let key: String
  func makeNSView(context: Context) -> ProbeView { let v = ProbeView(); v.key = key; return v }
  func updateNSView(_ v: ProbeView, context: Context) { v.key = key; v.report() }
}

final class ProbeView: NSView {
  var key = ""
  override func layout() { super.layout(); report() }
  override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); report() }
  override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); report() }
  override func hitTest(_ p: NSPoint) -> NSView? { nil }
  func report() {
    guard let w = window else { return }
    let rect = convert(bounds, to: nil)
    MainActor.assumeIsolated { Probe.frames[key] = (w.windowNumber, rect) }
  }
}

// MARK: The island

extension IslandRootView {
  /// The island's drawn edges and every card's drawn frame, in screen points, and the gaps between them.
  func probeReport(_ label: String, widgets: [WidgetKind], panel: NSWindow) -> String {
    let path = shape.shapeLayer.presentation()?.path ?? shape.shapeLayer.path ?? CGMutablePath()
    let o = panel.frame.origin
    let cards: [CGRect] = widgets.compactMap { Probe.frames["card-\($0.rawValue)"].map { $0.rect } }
    guard cards.count == widgets.count else { return "\(label): cards not reported (\(cards.count)/\(widgets.count))" }
    let y = cards[0].midY
    func edge(_ xs: StrideTo<CGFloat>) -> CGFloat? { xs.first { path.contains(CGPoint(x: $0, y: y)) } }
    let left = edge(stride(from: 0, to: bounds.width, by: 0.25)) ?? .nan
    let right = (edge(stride(from: bounds.width, to: 0, by: -0.25)) ?? .nan) + 0.25
    let bottom = stride(from: 0, to: bounds.height, by: 0.25).first { path.contains(CGPoint(x: cards[0].midX, y: $0)) } ?? .nan
    let header = bounds.maxY - layout.core.height
    var gaps = [cards[0].minX - left]
    for i in 1..<cards.count { gaps.append(cards[i].minX - cards[i - 1].maxX) }
    gaps.append(right - cards[cards.count - 1].maxX)
    let bottoms = cards.map { $0.minY - bottom }, tops = cards.map { header - $0.maxY }
    let f = { (v: [CGFloat]) in v.map { String(format: "%.1f", $0) }.joined(separator: ",") }
    let screenCards = cards.map { Probe.r($0.offsetBy(dx: o.x, dy: o.y)) }.joined(separator: " | ")
    return """
      \(label) panel=\(Probe.r(panel.frame)) shell x=\(String(format: "%.1f…%.1f", left + o.x, right + o.x)) \
      bottom=\(String(format: "%.1f", bottom + o.y)) cards=[\(screenCards)] \
      gapsLR=[\(f(gaps))] bottom=[\(f(bottoms))] top=[\(f(tops))] heights=[\(f(cards.map(\.height)))]
      """
  }

  /// The shell's drawn body right now (y-up, view coordinates): left/right edges halfway down the notch row (below the
  /// ears) and the bottom edge at the centre.
  var drawnBody: CGRect {
    let path = shape.shapeLayer.presentation()?.path ?? shape.shapeLayer.path ?? CGMutablePath()
    let y = bounds.maxY - layout.core.height / 2
    let l = stride(from: 0, to: bounds.width, by: 0.25).first { path.contains(CGPoint(x: $0, y: y)) } ?? 0
    let r = (stride(from: bounds.width, to: 0, by: -0.25).first { path.contains(CGPoint(x: $0, y: y)) } ?? 0) + 0.25
    let b = stride(from: 0, to: bounds.height, by: 0.25).first { path.contains(CGPoint(x: bounds.midX, y: $0)) } ?? 0
    return CGRect(x: l, y: b, width: r - l, height: bounds.maxY - b)
  }
}

extension AppDelegate {
  /// `-layoutProbe YES`: island probe over several widget sets; the user's layout is restored afterwards.
  func runIslandProbe() {
    let sets: [[WidgetKind]] = [prefs.layout.widgets, [.music, .clipboard], [.music], [.music, .shelf, .calendar],
                                [.music, .shelf, .calendar, .timer], [.calendar, .timer]]
    let saved = prefs.layout
    Task { [weak self] in
      guard let self else { return }
      try? await Task.sleep(for: .seconds(2))
      // The hover swell: how much it grows on each side and at the bottom.
      if let c = self.islands.first {
        let closed = c.root.drawnBody
        c.send(.enter); try? await Task.sleep(for: .seconds(0.34))   // dwell 0.08 + the swell's spring; the open starts at 0.36
        let swell = c.root.drawnBody
        let notch = c.root.bounds.width / 2 - c.model.layout.core.width / 2   // the hardware notch's left edge (view)
        let notchBottom = c.root.bounds.maxY - c.model.layout.core.height
        Probe.note(String(format: "swell past the notch: left=+%.1f right=+%.1f bottom=+%.1f (closed body %@ → peek body %@)",
                          notch - swell.minX, swell.maxX - (notch + c.model.layout.core.width), notchBottom - swell.minY,
                          Probe.r(closed), Probe.r(swell)))
        Probe.capture(c.panel, "island-0-swell")
        c.forceClose(); try? await Task.sleep(for: .seconds(1))
      }
      for (i, set) in sets.enumerated() {
        if set != self.prefs.layout.widgets { self.prefs.layout = WidgetLayout(set); try? await Task.sleep(for: .seconds(0.8)) }
        guard let c = self.islands.first else { continue }
        c.open(); try? await Task.sleep(for: .seconds(1.4))
        Probe.note(c.root.probeReport("open \(set.map(\.rawValue).joined(separator: "+"))", widgets: set, panel: c.panel))
        Probe.capture(c.panel, "island-\(i + 1)-\(set.map(\.rawValue).joined(separator: "-"))")
        c.forceClose(); try? await Task.sleep(for: .seconds(1))
      }
      if self.prefs.layout != saved { self.prefs.layout = saved }
      Probe.note("island done")
    }
  }

  /// `-probeSettings YES`: every page at the minimum and a larger size, light and dark.
  func runSettingsProbe() {
    Task { [weak self] in
      guard let self else { return }
      try? await Task.sleep(for: .seconds(1.5))
      self.showSettings(.general)
      try? await Task.sleep(for: .seconds(0.8))
      guard let w = NSApp.windows.first(where: { $0.title == "Notchpod Settings" }) else { Probe.note("settings: no window"); return }
      var problems = 0
      for (dark, size) in [(false, SettingsView.minSize), (true, SettingsView.minSize), (false, SettingsView.size), (true, CGSize(width: 1100, height: 760))] {
        w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        w.setContentSize(size)
        for p in SettingsPage.allCases {
          SettingsState.shared.page = p
          try? await Task.sleep(for: .seconds(0.45))
          let content = w.contentView?.bounds ?? .zero
          let sb = Probe.frames["settings-sidebar"]?.rect ?? .zero, dt = Probe.frames["settings-detail"]?.rect ?? .zero
          let page = Probe.frames["settings-page"]?.rect ?? .zero
          var bad: [String] = []
          if sb.minX < -0.5 { bad.append("sidebar starts left of the window") }
          if dt.maxX > content.maxX + 0.5 { bad.append("detail runs past the right edge") }
          if page.width > dt.width + 0.5 { bad.append("page wider than the detail column") }
          for (k, v) in Probe.frames where k.hasPrefix("settings-fit-") && (v.rect.minX < dt.minX - 0.5 || v.rect.maxX > dt.maxX + 0.5) {
            bad.append("\(k) \(Probe.r(v.rect)) outside the detail")
          }
          bad += Probe.overflow(in: w.contentView!)
          problems += bad.isEmpty ? 0 : 1
          let tag = "\(Int(size.width))x\(Int(size.height))-\(dark ? "dark" : "light")"
          Probe.note("settings \(p.rawValue) \(tag) window=\(Probe.r(content)) sidebar=\(Probe.r(sb)) detail=\(Probe.r(dt)) page=\(Probe.r(page)) \(bad.isEmpty ? "OK" : "CLIPPED: " + bad.joined(separator: "; "))")
          Probe.capture(w, "settings-\(tag)-\(p.rawValue)")
        }
      }
      w.appearance = nil
      Probe.note("settings done, pages with problems: \(problems)")
      w.close()
    }
  }
}
#endif

extension View {
  #if DEBUG
  /// Reports this view's drawn frame to the probe (only with a probe flag; otherwise nothing is attached).
  @ViewBuilder func probeFrame(_ key: String) -> some View {
    if Probe.enabled { background(ProbeReader(key: key)) } else { self }
  }
  #else
  @inline(__always) func probeFrame(_ key: String) -> Self { self }   // release: nothing
  #endif
}
