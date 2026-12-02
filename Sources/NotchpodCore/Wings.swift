/// A "wing" pop-up: the island widens around the notch, icon + label on the left, value on the right.
/// Shared by charging, volume, Bluetooth/AirPods, Focus and Now Playing.
public struct Wing: Equatable, Sendable {
  public enum Tint: String, Sendable { case white, green, orange, red }
  public var symbol: String      // SF Symbol name
  public var label: String
  public var value: String
  public var tint: Tint
  public var seconds: Double     // how long it stays before closing (one cancellable Task)
  /// Optional 0...1 level drawn as a thin bar under the value (volume, battery).
  public var level: Double?
  /// What it is about: decides whether it still shows while something fills the screen (Settings › Full Screen).
  public var kind: PopupKind
  /// Draw `level` as a ring beside the value instead of a bar, its stroke running from `ringFrom` to `level` as the
  /// pop-up appears (a device connecting fills it, one leaving empties it).
  public var ringFrom: Double?

  public init(symbol: String, label: String, value: String, tint: Tint = .white, seconds: Double = 2.0, level: Double? = nil,
              kind: PopupKind = .other, ringFrom: Double? = nil) {
    self.symbol = symbol; self.label = label; self.value = value; self.tint = tint; self.seconds = seconds; self.level = level
    self.kind = kind; self.ringFrom = ringFrom
  }
}

/// Every kind of pop-up, for the Full Screen table. `other` (Test, "Ready") is never listed and waits in full screen.
public enum PopupKind: String, CaseIterable, Sendable, Identifiable {
  case volume, lowBattery, veryLowBattery, timerDone, agentApproval, agent, music, charging, bluetooth, accessories, capture, unlock, downloads, clipboard, shelf, focus
  case other
  public var id: String { rawValue }
  public static let listed = allCases.filter { $0 != .other }
  public var title: String {
    switch self {
    case .volume: "Volume and mute"; case .lowBattery: "Low battery"; case .veryLowBattery: "Very low battery"; case .timerDone: "Timer done"
    case .agentApproval: "AI agent approvals"; case .agent: "AI agent updates"; case .music: "Song changes"
    case .charging: "Charging, unplugged, full"; case .bluetooth: "Bluetooth and AirPods"; case .downloads: "Downloads"
    case .accessories: "Mouse, keyboard and controller battery"; case .capture: "Microphone or camera in use"; case .unlock: "Unlock"
    case .clipboard: "Copied"; case .shelf: "Shelf, AirDrop, converted"; case .focus: "Focus"; case .other: "Other"
    }
  }
  public var symbol: String {
    switch self {
    case .volume: "speaker.wave.2.fill"; case .lowBattery: "battery.25percent"; case .veryLowBattery: "battery.0percent"; case .timerDone: "timer"
    case .agentApproval: "hand.raised.fill"; case .agent: "sparkle"; case .music: "music.note"; case .charging: "battery.100percent.bolt"
    case .bluetooth: "airpods"; case .accessories: "magicmouse.fill"; case .capture: "mic.fill"; case .unlock: "lock.open.fill"; case .downloads: "arrow.down.circle.fill"; case .clipboard: "doc.on.doc.fill"; case .shelf: "tray.full.fill"
    case .focus: "moon.fill"; case .other: "app"
    }
  }
  /// On by default: things you asked for (volume keys) or must not miss. Everything else waits until full screen ends.
  public var fullScreenDefault: Bool { [.volume, .lowBattery, .veryLowBattery, .timerDone].contains(self) }
}

/// The Full Screen table: per kind, does a pop-up still show while something fills the screen.
public enum FullScreenPopups {
  public static func shows(_ k: PopupKind, _ on: [PopupKind: Bool]) -> Bool { k != .other && (on[k] ?? k.fullScreenDefault) }

  /// The table from stored values (nil = never set). The old "Approvals still show in full screen" switch (1.1) becomes
  /// the approvals row, but only if the user had set it themselves: its old default (on) gives way to the new one (off).
  public static func load(stored: (PopupKind) -> Bool?, legacyApprovals: Bool?) -> [PopupKind: Bool] {
    Dictionary(uniqueKeysWithValues: PopupKind.listed.map { k in
      (k, stored(k) ?? (k == .agentApproval ? legacyApprovals : nil) ?? k.fullScreenDefault)
    })
  }
}

/// The island's visible state: open beats a wing, a wing beats peek, a live activity (compact) shows at rest
/// and swallows the peek (it is already wider than the peek shape).
public func displayedState(hover: IslandState, wingActive: Bool, compactActive: Bool = false) -> IslandState {
  if hover == .open { return .open }
  if wingActive { return .wing }
  if compactActive { return hover == .peek ? .compactPeek : .compact }
  return hover
}

func percent(_ x: Double) -> String { "\(Int((x * 100).rounded())) %" }

func short(_ s: String, _ n: Int = 12) -> String { s.count <= n ? s : String(s.prefix(n - 1)) + "…" }

// MARK: Power

/// One reading of the internal battery, parsed from `IOPSGetPowerSourceDescription` dictionaries.
public struct PowerSnapshot: Equatable, Sendable {
  public var onAC: Bool, charging: Bool, charged: Bool, percent: Int

  public init(onAC: Bool, charging: Bool, charged: Bool, percent: Int) {
    self.onAC = onAC; self.charging = charging; self.charged = charged; self.percent = percent
  }

  /// nil when there is no internal battery (Mac mini/Studio/iMac): hide all battery UI.
  public init?(descriptions: [[String: Any]]) {
    guard let b = descriptions.first(where: { ($0["Type"] as? String) == "InternalBattery" }),
          let cur = b["Current Capacity"] as? Int, let max = b["Max Capacity"] as? Int, max > 0 else { return nil }
    onAC = (b["Power Source State"] as? String) == "AC Power"
    charging = (b["Is Charging"] as? Bool) ?? false
    charged = (b["Is Charged"] as? Bool) ?? false
    percent = Int((Double(cur) / Double(max) * 100).rounded())
  }

  public static let lowThreshold = 20

  /// The wing for a change, or nil when nothing worth showing happened.
  public static func wing(from old: PowerSnapshot?, to new: PowerSnapshot) -> Wing? {
    let lvl = Double(new.percent) / 100, v = "\(new.percent) %"
    guard let old else { return nil }   // first reading at launch: silent
    if !old.onAC && new.onAC { return Wing(symbol: "battery.100percent.bolt", label: "Charging", value: v, tint: .green, seconds: 2.5, level: lvl, kind: .charging) }
    if old.onAC && !new.onAC {
      return Wing(symbol: "powerplug", label: "On battery", value: v, tint: new.percent <= lowThreshold ? .orange : .white, level: lvl, kind: .charging)
    }
    if new.onAC && new.percent >= 100 && old.percent < 100 { return Wing(symbol: "battery.100percent", label: "Charged", value: v, tint: .green, level: lvl, kind: .charging) }
    if !new.onAC && new.percent <= lowThreshold && old.percent > lowThreshold {
      return Wing(symbol: "battery.25percent", label: "Low battery", value: v, tint: .orange, seconds: 3, level: lvl, kind: .lowBattery)
    }
    if !new.onAC && new.percent <= 10 && old.percent > 10 {
      return Wing(symbol: "battery.0percent", label: "Very low", value: v, tint: .red, seconds: 3, level: lvl, kind: .veryLowBattery)
    }
    return nil
  }
}

// MARK: Volume

public struct VolumeReading: Equatable, Sendable {
  public var scalar: Double, muted: Bool
  public init(scalar: Double, muted: Bool) { self.scalar = scalar; self.muted = muted }

  /// nil when nothing visible changed (CoreAudio fires once per channel and on device switches).
  public static func wing(from old: VolumeReading?, to new: VolumeReading) -> Wing? {
    guard let old else { return nil }
    if old.muted == new.muted && abs(old.scalar - new.scalar) < 0.005 { return nil }
    let s = new.muted || new.scalar < 0.005 ? "speaker.slash.fill"
          : new.scalar < 0.34 ? "speaker.wave.1.fill" : new.scalar < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    return Wing(symbol: s, label: "Volume", value: new.muted ? "Muted" : percent(new.scalar), seconds: 1.5, level: new.muted ? 0 : new.scalar,
                kind: .volume)
  }
}

// MARK: Bluetooth

public enum BluetoothKind: Sendable { case headphones, keyboard, mouse, gamepad, other

  /// From the Bluetooth Class of Device (major/minor, as IOBluetoothDevice reports them).
  public init(major: UInt32, minor: UInt32) {
    switch major {
    case 0x04: self = .headphones                  // Audio/Video (headsets, headphones, speakers)
    case 0x05:                                       // Peripheral: minor bits 6–7 = keyboard / pointing
      let kp = minor & 0x30
      self = kp == 0x10 ? .keyboard : kp == 0x20 ? .mouse : (minor & 0x0F) == 0x02 ? .gamepad : kp == 0x30 ? .keyboard : .other
    default: self = .other
    }
  }

  public var symbol: String {
    switch self {
    case .headphones: "headphones"; case .keyboard: "keyboard"; case .mouse: "computermouse"
    case .gamepad: "gamecontroller"; case .other: "dot.radiowaves.left.and.right"
    }
  }
}

/// `vendorID` / `productID`: the device's Bluetooth Device ID record, when it has one (picks the AirPods / Beats model).
public func bluetoothWing(name: String, kind: BluetoothKind, connected: Bool, vendorID: Int? = nil, productID: Int? = nil) -> Wing {
  let sym = AppleAudio.symbol(vendorID: vendorID, productID: productID, name: name) ?? kind.symbol
  // No battery here: the App Store build has no public source for headphone battery, so no value is invented.
  return Wing(symbol: sym, label: short(name), value: connected ? "Connected" : "Disconnected", tint: connected ? .white : .orange,
              kind: .bluetooth)
}

/// AirPods and Beats: the SF Symbol of the exact model. Product symbols are shown as they are, never redrawn.
public enum AppleAudio {
  public static let vendor = 0x004C   // Apple's Bluetooth company ID (Beats uses it too)

  /// Bluetooth product ID → symbol. IDs from AppleDB (github.com/littlebyteorg/appledb, deviceFiles/AirPods and the Beats
  /// files: identifier "Device1,<product ID in decimal>"); 0x2024 also checked on a real AirPods Pro (2nd gen, USB-C).
  public static let symbols: [Int: String] = [
    0x2002: "airpods", 0x200F: "airpods", 0x2013: "airpods.gen3", 0x2019: "airpods.gen4", 0x201B: "airpods.gen4",
    0x200E: "airpods.pro", 0x2014: "airpods.pro", 0x2024: "airpods.pro", 0x2027: "airpods.pro", 0x2028: "airpods.pro",
    0x200A: "airpods.max", 0x201F: "airpods.max", 0x202D: "airpods.max",
    0x2006: "beats.headphones", 0x2007: "beats.headphones", 0x2009: "beats.headphones", 0x200C: "beats.headphones",
    0x2017: "beats.headphones", 0x2025: "beats.headphones",
    0x2005: "beats.earphones", 0x2010: "beats.earphones", 0x2003: "beats.powerbeats3", 0x200D: "beats.powerbeats",
    0x200B: "beats.powerbeats.pro", 0x201D: "beats.powerbeats.pro.2", 0x2011: "beats.studiobuds", 0x2016: "beats.studiobuds.plus",
    0x2012: "beats.fit.pro", 0x2026: "beats.solobuds", 0x201A: "beats.pill",
  ]

  /// nil when it isn't AirPods or Beats. Product ID first; the name only as a fallback (names can be changed).
  public static func symbol(vendorID: Int?, productID: Int?, name: String) -> String? {
    if vendorID == vendor, let p = productID, let s = symbols[p] { return s }
    let n = name.lowercased()
    guard n.contains("airpods") else { return nil }
    return n.contains("max") ? "airpods.max" : n.contains("pro") ? "airpods.pro" : "airpods"
  }
}

/// AirPods / Beats battery as the system reports it, in percent (0 = not reported). Only the website build reads it.
public struct AudioBattery: Equatable, Sendable {
  public var left: Int?, right: Int?, caseLevel: Int?, single: Int?

  public init(left: Int, right: Int, caseLevel: Int, single: Int) {
    func ok(_ x: Int) -> Int? { (1...100).contains(x) ? x : nil }
    self.left = ok(left); self.right = ok(right); self.caseLevel = ok(caseLevel); self.single = ok(single)
  }

  /// The level that runs out first: the lower earbud, or the one battery of over-ear headphones.
  public var lowest: Int? { [left, right].compactMap { $0 }.min() ?? single }

  /// The connect pop-up with battery: earbuds beside the ring (lower one drawn), case on the left. nil without earbud data,
  /// so the plain "Connected" pop-up shows instead (never a ring without a real level).
  public func wing(name: String, symbol: String) -> Wing? {
    guard let low = lowest else { return nil }
    let buds = if let l = left, let r = right, l != r { "L \(l) · R \(r)" } else if left == nil, let r = right { "R \(r) %" }
      else if right == nil, let l = left { "L \(l) %" } else { "\(low) %" }
    let lvl = Double(low) / 100
    return Wing(symbol: symbol, label: caseLevel.map { "Case \($0) %" } ?? short(name, 15), value: buds, tint: AccessoryBattery.tint(low),
                seconds: Self.seconds, level: lvl, kind: .bluetooth, ringFrom: 0)
  }

  /// AirPods pop-ups stay a little longer, so the re-read (`recheck` s after connecting) lands while one is visible.
  public static let seconds = 4.5, recheck = 3.5
}

extension Wing {
  /// A later reading for a pop-up already shown (AirPods battery arriving late): the wing that replaces it in place, its
  /// ring running on from the old level. nil when `shown` is no longer `original` (it closed, or another pop-up took
  /// over): a late reading never opens a second pop-up.
  public static func inPlace(shown: Wing?, original: Wing, with new: Wing) -> Wing? {
    guard let shown, shown == original else { return nil }
    var w = new
    if w.ringFrom != nil { w.ringFrom = shown.level ?? 0 }
    return w
  }
}

// MARK: Accessories (Magic Mouse / Keyboard / Trackpad, other HID devices that report a battery, game controllers)

public enum AccessoryKind: String, Sendable {
  case mouse, magicMouse, keyboard, trackpad, controller, other

  /// From the name the device reports ("Magic Mouse", "Magic Keyboard with Touch ID", "Xbox Wireless Controller").
  /// Names can be renamed by the user, so anything unknown is a generic accessory.
  public init(name: String, controller: Bool = false) {
    let n = name.lowercased()
    self = controller || n.contains("controller") || n.contains("gamepad") ? .controller
      : n.contains("trackpad") ? .trackpad : n.contains("keyboard") ? .keyboard
      : n.contains("magic mouse") ? .magicMouse : n.contains("mouse") ? .mouse : .other
  }

  /// SF Symbols only (product symbols are shown as they are, never redrawn). There is no trackpad symbol.
  public var symbol: String {
    switch self {
    case .mouse: "computermouse.fill"; case .magicMouse: "magicmouse.fill"; case .keyboard: "keyboard.fill"
    case .trackpad: "rectangle.and.hand.point.up.left.fill"; case .controller: "gamecontroller.fill"; case .other: "dot.radiowaves.left.and.right"
    }
  }
}

public enum AccessoryBattery {
  public static let low = 10

  public static func tint(_ percent: Int) -> Wing.Tint { percent <= low ? .red : percent <= 20 ? .orange : .green }

  /// Connected: the ring fills to the battery level. Disconnected: it empties from the last known level.
  public static func wing(name: String, kind: AccessoryKind, percent: Int?, connected: Bool) -> Wing {
    let lvl = percent.map { Double($0) / 100 }
    if connected {
      return Wing(symbol: kind.symbol, label: short(name, 15), value: percent.map { "\($0) %" } ?? "Connected",
                  tint: percent.map(tint) ?? .white, seconds: 2.5, level: lvl, kind: .accessories, ringFrom: lvl == nil ? nil : 0)
    }
    return Wing(symbol: kind.symbol, label: short(name, 15), value: "Disconnected", tint: .orange, seconds: 2, level: lvl == nil ? nil : 0,
                kind: .accessories, ringFrom: lvl)
  }

  public static func lowWing(name: String, kind: AccessoryKind, percent: Int) -> Wing {
    let lvl = Double(percent) / 100
    return Wing(symbol: kind.symbol, label: short(name), value: "\(percent) %", tint: .red, seconds: 3, level: lvl, kind: .accessories, ringFrom: lvl)
  }

  /// One low-battery warning per device and charge: warn when it reaches `low` %, again only after it went above
  /// `low` + 5 % (charged) and came back down.
  public struct Warnings: Sendable {
    public private(set) var warned: Set<String> = []
    public init() {}
    public mutating func check(_ id: String, percent: Int) -> Bool {
      if percent > AccessoryBattery.low + 5 { warned.remove(id); return false }
      guard percent <= AccessoryBattery.low else { return false }
      return warned.insert(id).inserted
    }
  }
}

// MARK: Unlock

/// A small pop-up as the screen unlocks: the lock opens beside the notch.
public let unlockWing = Wing(symbol: "lock.open.fill", label: "Unlocked", value: "", tint: .white, seconds: 1.4, kind: .unlock)

// MARK: Focus

public func focusWing(on: Bool) -> Wing {
  Wing(symbol: on ? "moon.fill" : "moon", label: "Focus", value: on ? "On" : "Off", kind: .focus)
}

// MARK: Now Playing (Music / Spotify distributed notifications)

public struct NowPlaying: Equatable, Sendable {
  public var title: String, artist: String, playing: Bool, source: String
  public init(title: String, artist: String, playing: Bool, source: String) {
    self.title = title; self.artist = artist; self.playing = playing; self.source = source
  }

  /// `com.apple.Music.playerInfo` and `com.spotify.client.PlaybackStateChanged` share these keys.
  public init?(userInfo: [AnyHashable: Any]?, source: String) {
    guard let u = userInfo, let state = u["Player State"] as? String else { return nil }
    title = (u["Name"] as? String) ?? ""; artist = (u["Artist"] as? String) ?? ""
    playing = state == "Playing"; self.source = source
  }

  public static func wing(from old: NowPlaying?, to new: NowPlaying) -> Wing? {
    if let old, old == new { return nil }
    if let old, old.title == new.title, old.artist == new.artist, old.playing == new.playing { return nil }
    return Wing(symbol: new.playing ? "play.fill" : "pause.fill", label: short(new.title.isEmpty ? new.source : new.title),
                value: short(new.artist.isEmpty ? (new.playing ? "Playing" : "Paused") : new.artist, 11), kind: .music)
  }
}
