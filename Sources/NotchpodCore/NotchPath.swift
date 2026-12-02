// Outline adapted from DynamicNotchKit's NotchShape.swift (MIT, Copyright (c) 2025 Kai Azim).
// https://github.com/MrKai77/DynamicNotchKit — full notice in THIRD_PARTY.md.
// Changes: a CGPath for Core Animation instead of a SwiftUI Shape; radii clamped so a mid-spring frame never folds.
import CoreGraphics

public extension IslandLayout {
  /// Fixed panel size (the union of every state's window). The window never resizes: only the shape animates.
  var panelFrame: CGRect { IslandState.allCases.map(windowFrame).reduce(bubbleWindow) { $0.union($1) } }

  /// Room for the second live activity's bubble right of the widest (swollen) pill, mirrored so the panel stays centred.
  private var bubbleWindow: CGRect {
    let s = compactShape(side: Self.wingWidth, swollen: true), w = s.width + 2 * (Self.bubbleGap + core.height)
    return CGRect(x: core.midX - w / 2, y: screen.frame.maxY - s.height, width: w, height: s.height)
  }

  /// A state's shape rect inside the panel, top-centred, in y-up (AppKit/Core Animation) coordinates.
  func shapeRect(_ state: IslandState) -> CGRect {
    let s = shape(state), p = panelFrame.size
    return CGRect(x: (p.width - s.width) / 2, y: p.height - s.height, width: s.width, height: s.height)
  }

  /// The island outline for a state: concave top "ears", convex bottom corners. Every state yields the same
  /// elements in the same order, so Core Animation can interpolate (spring) between any two of them point by point.
  func path(_ state: IslandState) -> CGPath {
    let s = shape(state)
    return islandPath(in: shapeRect(state), top: s.topRadius, bottom: s.bottomRadius)
  }

  /// A pop-up's outline for its own side width (see `wingSide(content:)`).
  func wingPath(side: CGFloat) -> CGPath { path(.wing, side: side) }

  /// Any state's outline with a content-sized side (pop-ups, live activities).
  func path(_ state: IslandState, side: CGFloat?) -> CGPath { path(shape(state, side: side)) }

  /// Any shape's outline, top-centred in the panel.
  func path(_ s: ShapeSize) -> CGPath {
    let p = panelFrame.size
    return islandPath(in: CGRect(x: (p.width - s.width) / 2, y: p.height - s.height, width: s.width, height: s.height), top: s.topRadius, bottom: s.bottomRadius)
  }

  /// The pill pulled in before a swap: `Motion.squashFactor` of its width, never narrower than the notch.
  func squashed(_ s: ShapeSize) -> ShapeSize {
    ShapeSize(width: max((s.width * Motion.squashFactor).rounded(), core.width), height: s.height, topRadius: s.topRadius, bottomRadius: s.bottomRadius)
  }
}

/// The outline in any rect (y-up). Shared by the live island and the SwiftUI previews (tour, Settings, snapshots),
/// so every picture of the island is the same shape.
public func islandPath(in r: CGRect, top topRadius: CGFloat, bottom bottomRadius: CGFloat) -> CGPath {
    let s = (topRadius: topRadius, bottomRadius: bottomRadius)
    let t = max(0, min(s.topRadius, r.width / 4))
    let b = max(0, min(s.bottomRadius, r.height - t, (r.width - 2 * t) / 2))
    let top = r.maxY, bot = r.minY   // y-up: the top edge is maxY
    let p = CGMutablePath()
    p.move(to: CGPoint(x: r.minX, y: top))
    p.addQuadCurve(to: CGPoint(x: r.minX + t, y: top - t), control: CGPoint(x: r.minX + t, y: top))
    p.addLine(to: CGPoint(x: r.minX + t, y: bot + b))
    p.addQuadCurve(to: CGPoint(x: r.minX + t + b, y: bot), control: CGPoint(x: r.minX + t, y: bot))
    p.addLine(to: CGPoint(x: r.maxX - t - b, y: bot))
    p.addQuadCurve(to: CGPoint(x: r.maxX - t, y: bot + b), control: CGPoint(x: r.maxX - t, y: bot))
    p.addLine(to: CGPoint(x: r.maxX - t, y: top - t))
    p.addQuadCurve(to: CGPoint(x: r.maxX, y: top), control: CGPoint(x: r.maxX - t, y: top))
    p.closeSubpath()
    return p
}
