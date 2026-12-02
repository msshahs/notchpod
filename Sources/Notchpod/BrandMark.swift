import AppKit
import SwiftUI

// The brand, in one file (plus the default accent `Accent.champagne` in NotchpodCore/Layout.swift and the icon artwork
// Resources/AppIcon.svg + AppIcon-small.svg, rendered into AppIcon.icns by scripts/make-icon.sh).
// Icon "Mini Open Island", accent Champagne #F4B860, menu-bar glyph L1 (an empty island outline over a MacBook outline).

extension Brand {
  static let podHex: UInt32 = 0xF4B860   // Champagne: glows in window artwork; the default accent

  /// Glyph L1 as one fillable path in its 36 × 36 box, y-down.
  nonisolated(unsafe) static let glyphPath: CGPath = {   // immutable once built
    let p = CGMutablePath()
    let island = CGMutablePath()   // the empty island hanging from the top edge
    island.move(to: CGPoint(x: 8.5, y: 2)); island.addLine(to: CGPoint(x: 27.5, y: 2)); island.addLine(to: CGPoint(x: 27.5, y: 3.6))
    island.addQuadCurve(to: CGPoint(x: 23.9, y: 7.2), control: CGPoint(x: 27.5, y: 7.2)); island.addLine(to: CGPoint(x: 12.1, y: 7.2))
    island.addQuadCurve(to: CGPoint(x: 8.5, y: 3.6), control: CGPoint(x: 8.5, y: 7.2)); island.closeSubpath()
    p.addPath(island.copy(strokingWithWidth: 1.9, lineCap: .round, lineJoin: .round, miterLimit: 4))
    let lid = CGMutablePath()      // the MacBook's lid with its notch
    lid.move(to: CGPoint(x: 5, y: 15.5)); lid.addQuadCurve(to: CGPoint(x: 7.5, y: 13), control: CGPoint(x: 5, y: 13))
    lid.addLine(to: CGPoint(x: 14.5, y: 13)); lid.addLine(to: CGPoint(x: 14.5, y: 13.8))
    lid.addQuadCurve(to: CGPoint(x: 16.7, y: 16), control: CGPoint(x: 14.5, y: 16)); lid.addLine(to: CGPoint(x: 19.3, y: 16))
    lid.addQuadCurve(to: CGPoint(x: 21.5, y: 13.8), control: CGPoint(x: 21.5, y: 16)); lid.addLine(to: CGPoint(x: 21.5, y: 13))
    lid.addLine(to: CGPoint(x: 28.5, y: 13)); lid.addQuadCurve(to: CGPoint(x: 31, y: 15.5), control: CGPoint(x: 31, y: 13))
    lid.addLine(to: CGPoint(x: 31, y: 28)); lid.addQuadCurve(to: CGPoint(x: 29, y: 30), control: CGPoint(x: 31, y: 30))
    lid.addLine(to: CGPoint(x: 7, y: 30)); lid.addQuadCurve(to: CGPoint(x: 5, y: 28), control: CGPoint(x: 5, y: 30)); lid.closeSubpath()
    p.addPath(lid.copy(strokingWithWidth: 2.1, lineCap: .round, lineJoin: .round, miterLimit: 4))
    p.addPath(CGPath(roundedRect: CGRect(x: 1.5, y: 31.6, width: 33, height: 2.8), cornerWidth: 1.3, cornerHeight: 1.3, transform: nil))
    return p
  }()

  /// The menu-bar glyph L1, 18 pt, a template image (the system tints it for light and dark menu bars).
  static func menuGlyph() -> NSImage {
    let img = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { r in
      guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
      ctx.scaleBy(x: r.width / 36, y: r.height / 36)
      ctx.setFillColor(NSColor.black.cgColor)
      ctx.addPath(glyphPath); ctx.fillPath(using: .winding)
      ctx.setAlpha(0.5); ctx.fillEllipse(in: CGRect(x: 18 - 0.95, y: 10.2 - 0.95, width: 1.9, height: 1.9))   // the island's light
      return true
    }
    img.isTemplate = true
    img.accessibilityDescription = "Notchpod"
    return img
  }

  /// The app icon: the bundled AppIcon.icns, or (offscreen renders via `swift run`) the one in Resources/.
  @MainActor static let appIcon: NSImage = {
    let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns") ?? URL(fileURLWithPath: "Resources/AppIcon.icns")
    return NSImage(contentsOf: url) ?? NSApplication.shared.applicationIconImage
  }()
}

/// Glyph L1 as a SwiftUI shape (the island's top row): fills any square.
struct GlyphMark: Shape {
  func path(in rect: CGRect) -> Path {
    let k = min(rect.width, rect.height) / 36
    var t = CGAffineTransform(translationX: rect.midX - 18 * k, y: rect.midY - 18 * k).scaledBy(x: k, y: k)
    return Path(Brand.glyphPath.copy(using: &t) ?? Brand.glyphPath)
  }
}

/// The brand mark in windows (Settings sidebar, About, the tour): the app icon. `progress` 0…1 lets the tour pop it in.
struct PodMark: View {
  var progress: Double = 1
  var body: some View {
    Image(nsImage: Brand.appIcon).resizable().interpolation(.high).aspectRatio(1, contentMode: .fit)
      .scaleEffect(0.7 + 0.3 * progress).opacity(progress)
      .accessibilityHidden(true)
  }
}
