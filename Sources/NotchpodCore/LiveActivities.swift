import CoreGraphics
import Foundation

/// A live activity beside the notch at rest. Several can run at once: the most important one sits in the pill, a
/// second one in a small round bubble right of it (iPhone-style split).
public enum LiveKind: String, Sendable, CaseIterable {
  case agent, timer, stopwatch, capture, download, music, hotspot, calendar
  /// The next event needs its text; every other activity reads as a single glyph in the bubble.
  public var fitsBubble: Bool { self != .calendar }
}

/// Which activity is in the pill and which in the bubble.
public struct LivePair: Equatable, Sendable {
  public var main: LiveKind?, bubble: LiveKind?
  public init(main: LiveKind? = nil, bubble: LiveKind? = nil) { self.main = main; self.bubble = bubble }
  public static let none = LivePair()

  /// `active`: everything running, most important first. `urgent` (an agent waiting for you, a finished timer) always
  /// takes the pill. Otherwise the pill keeps what it showed, so nothing jumps: a newcomer buds off into the bubble,
  /// and when the pill's activity ends the bubble merges back and takes the pill.
  public static func arrange(_ active: [LiveKind], urgent: LiveKind? = nil, previous: LivePair) -> LivePair {
    guard !active.isEmpty else { return .none }
    let main = [urgent, previous.main, previous.bubble].compactMap { $0 }.first { active.contains($0) } ?? active[0]
    let rest = active.filter { $0 != main && $0.fitsBubble }
    let bubble = previous.bubble.flatMap { rest.contains($0) ? $0 : nil } ?? rest.first
    return LivePair(main: main, bubble: bubble)
  }

  /// One activity only (a display or setting without the bubble).
  public var single: LivePair { LivePair(main: main) }
}

/// Spring position 0 → 1 at time `t` for a perceptual duration and bounce (the same curve Core Animation's
/// `CASpringAnimation(perceptualDuration:bounce:)` draws: ω = 2π / duration, damping ratio = 1 − bounce).
public func springProgress(_ t: Double, _ s: SpringToken) -> Double {
  guard t > 0 else { return 0 }
  let w = 2 * Double.pi / s.duration, z = 1 - s.bounce
  if z < 1 {
    let wd = w * (1 - z * z).squareRoot()
    return 1 - exp(-z * w * t) * (cos(wd * t) + z * w / wd * sin(wd * t))
  }
  return 1 - exp(-w * t) * (1 + w * t)
}

public extension IslandLayout {
  static let bubbleGap: CGFloat = 7   // between the pill's outer edge (ears included) and the bubble

  /// The bubble for a live activity whose pill has `side` pt each side (`swollen`: its hover swell); panel
  /// coordinates, y-up. A circle as tall as the notch row.
  func bubbleRect(side: CGFloat, swollen: Bool = false) -> CGRect {
    let s = compactShape(side: side, swollen: swollen), p = panelFrame.size, d = core.height
    return CGRect(x: (p.width + s.width) / 2 + Self.bubbleGap, y: p.height - d, width: d, height: d)
  }

  /// The bubble tucked inside the right end of a pill `pillWidth` wide (where it starts and where it merges back),
  /// hidden behind the black pill.
  func bubbleTuck(pillWidth: CGFloat) -> CGRect {
    let p = panelFrame.size, d = core.height
    return CGRect(x: (p.width + max(pillWidth, core.width)) / 2 - d, y: p.height - d, width: d, height: d)
  }

  /// The pinching neck between the pill's right end (`from`, panel x) and the bubble's centre (`to`) at pinch
  /// `n` (1 = a full-height band, 0 = gone). Same elements at every `n`, so Core Animation can interpolate.
  func neckPath(from: CGFloat, to: CGFloat, n: CGFloat) -> CGPath {
    let h = core.height, cy = panelFrame.size.height - h / 2, mx = (from + to) / 2
    let he = (h - 6) * min(1, n * 1.6), m = (h - 6) / 2 * n * n, k = 2 * m - he / 2   // midpoint half-height = m
    let p = CGMutablePath()
    p.move(to: CGPoint(x: from, y: cy + he / 2))
    p.addQuadCurve(to: CGPoint(x: to, y: cy + he / 2), control: CGPoint(x: mx, y: cy + k))
    p.addLine(to: CGPoint(x: to, y: cy - he / 2))
    p.addQuadCurve(to: CGPoint(x: from, y: cy - he / 2), control: CGPoint(x: mx, y: cy - k))
    p.closeSubpath()
    return p
  }
}

/// The microphone and/or a camera in use by another app (read from CoreAudio / CoreMediaIO state; we record nothing).
public struct CaptureState: Equatable, Sendable {
  public var mic: Bool, camera: Bool
  public var app: String?   // the app using the microphone, when CoreAudio says which (cameras don't)
  public init(mic: Bool = false, camera: Bool = false, app: String? = nil) { self.mic = mic; self.camera = camera; self.app = app }
  public static let idle = CaptureState()

  public var active: Bool { mic || camera }
  /// Apple's colours: green for the camera, orange for the microphone.
  public var symbol: String { camera ? "video.fill" : "mic.fill" }
  public var what: String { mic && camera ? "Camera and mic" : camera ? "Camera" : "Microphone" }
  /// The pill's text: the app when known ("zoom.us"), else what is in use.
  public var short: String { app.map { NotchpodCore.short($0, 11) } ?? (camera ? "Camera" : "Mic") }

  /// A pop-up when something starts using the microphone or a camera (not when it stops, not when only the app name
  /// changes).
  public static func wing(from old: CaptureState, to new: CaptureState) -> Wing? {
    guard (new.mic && !old.mic) || (new.camera && !old.camera) else { return nil }
    return Wing(symbol: new.symbol, label: new.app.map { NotchpodCore.short($0, 14) } ?? "In use", value: new.what,
                tint: new.camera ? .green : .orange, kind: .capture)
  }
}

/// The music card's "What's playing?" state (song recognition with ShazamKit, opt-in).
public enum SongRecognition: Equatable, Sendable {
  case idle, listening
  case found(title: String, artist: String, link: URL?)
  case failed(String)

  public static let micOff = "Microphone access is off for Notchpod. Turn it on in System Settings › Privacy & Security › Microphone."
  public static let noMatch = "No match. Try again closer to the sound. With headphones on, the microphone can't hear your Mac."
  public static let notSetUp = "Couldn't look up the song. Check the internet connection; if it keeps failing, song recognition isn't set up for this copy of Notchpod."

  /// ShazamKit's error 202 (match attempt failed): what it returns when the app isn't set up for the ShazamKit
  /// service, and also when Apple's service can't be reached.
  public static func message(domain: String, code: Int) -> String {
    domain == "com.apple.ShazamKit" && code == 202 ? notSetUp : "Song recognition didn't work this time (error \(code)). Try again."
  }
}
