import AppKit
import AudioToolbox
import CoreAudio
import CoreMediaIO
import GameController
import IOBluetooth
import IOKit.ps
import Network
import NotchpodCore
import notify

// Every source here is push-based: the process sleeps until the system posts something.
// None needs Accessibility. Each logs its registration result so the sandbox run is evidence.

// MARK: Power (notify(3) keys from IOPowerSources.h)

@MainActor final class PowerSource {
  var onChange: (PowerSnapshot?, PowerSnapshot) -> Void = { _, _ in }
  private(set) var last: PowerSnapshot?
  private var tokens: [Int32] = []
  private var anyToken: Int32?

  /// probe: also keep the frequent any-change key, so a real system post reaches us within ~1 min (evidence run).
  var probe = false

  func start() {
    // Plug/unplug and the system's low-battery warning: these never fire while idle on battery.
    for key in [kIOPSNotifyPowerSource, kIOPSNotifyLowBattery] { tokens.append(register(key)) }
    read()
  }

  func stop() { (tokens + [anyToken].compactMap { $0 }).forEach { notify_cancel($0) }; tokens = []; anyToken = nil }

  private func register(_ key: String) -> Int32 {
    var t: Int32 = 0
    let status = notify_register_dispatch(key, &t, .main) { [weak self] _ in MainActor.assumeIsolated { self?.read(key) } }
    log.info("power register \(key, privacy: .public) status=\(status, privacy: .public)")
    return t
  }

  func read(_ why: String = "start") {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
    let descs = list.compactMap { IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any] }
    guard let now = PowerSnapshot(descriptions: descs) else { log.info("power: no internal battery"); return }
    log.info("event power via=\(why, privacy: .public) ac=\(now.onAC, privacy: .public) charging=\(now.charging, privacy: .public) pct=\(now.percent, privacy: .public)")
    let old = last; last = now
    // "Charged" needs the frequent any-change key; subscribe only while on AC, where it costs no battery.
    let wantAny = probe || (now.onAC && now.percent < 100)
    if wantAny, anyToken == nil { anyToken = register(kIOPSNotifyAnyPowerSource) }
    if !wantAny, let t = anyToken { notify_cancel(t); anyToken = nil; log.info("power any-change key dropped") }
    onChange(old, now)
  }
}

// MARK: Volume (CoreAudio property listeners: observes, never replaces the system HUD)

@MainActor final class VolumeSource {
  var onChange: (VolumeReading?, VolumeReading) -> Void = { _, _ in }
  private(set) var last: VolumeReading?
  private var device = AudioObjectID(kAudioObjectUnknown)
  private var deviceBlock: AudioObjectPropertyListenerBlock?
  private var valueBlock: AudioObjectPropertyListenerBlock?

  private static var defaultOutput = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
  private static var volume = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                                         mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
  private static var mute = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                                       mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)

  func start() {
    let b: AudioObjectPropertyListenerBlock = { [weak self] _, _ in MainActor.assumeIsolated { self?.bind() } }
    deviceBlock = b
    let s = AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &Self.defaultOutput, .main, b)
    log.info("volume register default-device status=\(s, privacy: .public)")
    bind()
  }

  func stop() {
    unbindDevice()
    if let b = deviceBlock { AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &Self.defaultOutput, .main, b) }
    deviceBlock = nil
  }

  private func unbindDevice() {
    guard let b = valueBlock, device != kAudioObjectUnknown else { return }
    AudioObjectRemovePropertyListenerBlock(device, &Self.volume, .main, b)
    AudioObjectRemovePropertyListenerBlock(device, &Self.mute, .main, b)
    valueBlock = nil
  }

  private func bind() {
    unbindDevice()
    var id = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &Self.defaultOutput, 0, nil, &size, &id)
    device = id
    let b: AudioObjectPropertyListenerBlock = { [weak self] _, _ in MainActor.assumeIsolated { self?.read() } }
    valueBlock = b
    let s1 = AudioObjectAddPropertyListenerBlock(id, &Self.volume, .main, b)
    let s2 = AudioObjectAddPropertyListenerBlock(id, &Self.mute, .main, b)
    log.info("volume bind device=\(id, privacy: .public) volume-listener=\(s1, privacy: .public) mute-listener=\(s2, privacy: .public)")
    last = nil   // a device switch is not a volume change: next reading is the new baseline
    read()
  }

  private func read() {
    var v: Float32 = 0, m: UInt32 = 0, size = UInt32(MemoryLayout<Float32>.size)
    // Devices without a software volume (some HDMI/USB) fail here: no wing, by design.
    guard AudioObjectGetPropertyData(device, &Self.volume, 0, nil, &size, &v) == noErr else { return }
    size = UInt32(MemoryLayout<UInt32>.size)
    _ = AudioObjectGetPropertyData(device, &Self.mute, 0, nil, &size, &m)
    let now = VolumeReading(scalar: Double(v), muted: m != 0)
    if now != last { log.info("event volume scalar=\(v, privacy: .public) muted=\(m, privacy: .public)") }
    let old = last; last = now
    onChange(old, now)
  }
}

// MARK: Bluetooth (IOBluetooth connect notifications; opt-in because macOS asks for Bluetooth permission)

@MainActor final class BluetoothSource: NSObject {
  var onWing: (Wing, _ deviceName: String) -> Void = { _, _ in }
  /// Website build: the AirPods battery re-read, applied to the pop-up still on screen (never a new one).
  var onUpdate: (_ shown: Wing, _ new: Wing) -> Void = { _, _ in }
  private var connectNote: IOBluetoothUserNotification?
  private var live = Set<String>()   // addresses: IOBluetooth sends some connects twice, which also doubled disconnects
  private var disconnectNotes: [IOBluetoothUserNotification] = []
  private var startedAt = Date()

  private(set) var running = false

  func start() {
    guard !running else { return }
    running = true
    startedAt = Date()
    connectNote = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(connected(_:device:)))
    log.info("bluetooth register connect-notifications ok=\(self.connectNote != nil, privacy: .public)")
  }

  func stop() {
    running = false
    connectNote?.unregister(); connectNote = nil
    disconnectNotes.forEach { $0.unregister() }; disconnectNotes = []; live = []
  }

  // IOBluetooth may call these on a CoreBluetooth queue (seen on 26.6): hop to the main actor first.
  @objc nonisolated private func connected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
    let ref = UnsafeTransfer((note, device))
    DispatchQueue.main.async { MainActor.assumeIsolated { self.handleConnect(ref.value.1) } }
  }

  @objc nonisolated private func disconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
    let ref = UnsafeTransfer((note, device))
    DispatchQueue.main.async { MainActor.assumeIsolated { self.handleDisconnect(ref.value.0, ref.value.1) } }
  }

  private func handleConnect(_ device: IOBluetoothDevice) {
    guard live.insert(device.addressString ?? "").inserted else { return }
    if let n = device.register(forDisconnectNotification: self, selector: #selector(disconnected(_:device:))) { disconnectNotes.append(n) }
    // Registration replays already-connected devices straight away; those aren't news.
    let replay = Date().timeIntervalSince(startedAt) < 2
    log.info("event bluetooth connect replay=\(replay, privacy: .public) class=\(device.deviceClassMajor, privacy: .public)/\(device.deviceClassMinor, privacy: .public) name=\(device.name ?? "?", privacy: .private)")
    guard !replay else { return }
    let w = wing(device, connected: true)
    onWing(w, device.name ?? "")
    #if WEBSITE
    // AirPods / Beats report their battery a moment after connecting (the first read may be the values cached before the
    // last disconnect): read once more and, if it changed, update the pop-up in place.
    guard Self.audio(device) != nil else { return }
    let first = Self.battery(device), addr = device.addressString ?? ""
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(AudioBattery.recheck))
      guard let self, self.live.contains(addr), let b = Self.battery(device), b != first,
            let bw = b.wing(name: device.name ?? "", symbol: w.symbol) else { return }
      self.onUpdate(w, bw)
    }
    #endif
  }

  private func handleDisconnect(_ note: IOBluetoothUserNotification, _ device: IOBluetoothDevice) {
    note.unregister(); disconnectNotes.removeAll { $0 === note }
    guard live.remove(device.addressString ?? "") != nil else { return }
    log.info("event bluetooth disconnect name=\(device.name ?? "?", privacy: .private)")
    onWing(wing(device, connected: false), device.name ?? "")
  }

  private func wing(_ d: IOBluetoothDevice, connected: Bool) -> Wing {
    let id = Self.deviceID(d)
    let w = bluetoothWing(name: d.name ?? "Bluetooth device", kind: BluetoothKind(major: d.deviceClassMajor, minor: d.deviceClassMinor),
                          connected: connected, vendorID: id?.vendor, productID: id?.product)
    #if WEBSITE
    if connected, Self.audio(d) != nil {
      if let b = Self.battery(d)?.wing(name: d.name ?? "", symbol: w.symbol) { return b }
      var plain = w; plain.seconds = AudioBattery.seconds; return plain
    }
    #endif
    return w
  }

  /// Vendor and product ID from the Device ID profile's SDP record (public IOBluetooth, cached by the system at pairing).
  private static func deviceID(_ d: IOBluetoothDevice) -> (vendor: Int, product: Int)? {
    guard let r = d.getServiceRecord(for: IOBluetoothSDPUUID(uuid16: 0x1200)),   // PnP Information
          let v = r.getAttributeDataElement(0x0201)?.getNumberValue()?.intValue,
          let p = r.getAttributeDataElement(0x0202)?.getNumberValue()?.intValue else { return nil }
    return (v, p)
  }

  #if WEBSITE
  private static func audio(_ d: IOBluetoothDevice) -> String? {
    let id = deviceID(d)
    return AppleAudio.symbol(vendorID: id?.vendor, productID: id?.product, name: d.name ?? "")
  }

  /// Website build only: IOBluetoothDevice's undocumented battery properties (the levels System Settings shows), read
  /// on connect and once 4 s later; no polling. nil when the device reports none. Never compiled into the App Store build.
  private static func battery(_ d: IOBluetoothDevice) -> AudioBattery? {
    func v(_ k: String) -> Int { d.responds(to: NSSelectorFromString(k)) ? (d.value(forKey: k) as? Int ?? 0) : 0 }
    let b = AudioBattery(left: v("batteryPercentLeft"), right: v("batteryPercentRight"), caseLevel: v("batteryPercentCase"),
                         single: v("batteryPercentSingle"))
    return b.lowest == nil ? nil : b
  }
  #endif
}

// MARK: Accessories (IOKit matching notifications + GameController; no permission, no polling)

/// Magic Mouse / Keyboard / Trackpad and other HID devices that report `BatteryPercent` in the I/O Registry (read
/// through public IOKit calls, allowed in the sandbox), plus game controllers (GameController battery). Connect and
/// disconnect are pushed by IOKit / GameController; the battery has no change event, so it is read again on island
/// open, wake and power events (`refresh`).
@MainActor final class AccessorySource {
  struct Device { var name: String, kind: AccessoryKind, percent: Int? }
  var onWing: (Wing) -> Void = { _ in }
  private(set) var devices: [String: Device] = [:]
  private(set) var shownAt: [String: Date] = [:]   // device name → last connect/disconnect pop-up   // by registry entry id / controller identity
  private var port: IONotificationPortRef?
  private var iterators: [io_iterator_t] = []
  private var observers: [NSObjectProtocol] = []
  private var warnings = AccessoryBattery.Warnings()
  private static let service = "AppleDeviceManagementHIDEventService"

  func start() {
    guard port == nil, let p = IONotificationPortCreate(kIOMainPortDefault) else { return }
    port = p
    CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(p).takeUnretainedValue(), .defaultMode)
    let me = Unmanaged.passUnretained(self).toOpaque()
    for (type, connected) in [(kIOFirstMatchNotification, true), (kIOTerminatedNotification, false)] {
      var it: io_iterator_t = 0
      let cb: IOServiceMatchingCallback = connected
        ? { ctx, it in MainActor.assumeIsolated { Unmanaged<AccessorySource>.fromOpaque(ctx!).takeUnretainedValue().drain(it, connected: true, announce: true) } }
        : { ctx, it in MainActor.assumeIsolated { Unmanaged<AccessorySource>.fromOpaque(ctx!).takeUnretainedValue().drain(it, connected: false, announce: true) } }
      let r = IOServiceAddMatchingNotification(p, type, IOServiceMatching(Self.service), cb, me, &it)
      log.info("accessories register \(connected ? "match" : "terminate", privacy: .public) status=\(r, privacy: .public)")
      drain(it, connected: connected, announce: false)   // arms the notification; devices already there aren't news
      iterators.append(it)
    }
    GCController.shouldMonitorBackgroundEvents = true
    let nc = NotificationCenter.default
    for (name, connected) in [(Notification.Name.GCControllerDidConnect, true), (.GCControllerDidDisconnect, false)] {
      observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
        let c = UnsafeTransfer(n.object as? GCController)
        MainActor.assumeIsolated { if let gc = c.value { self?.controller(gc, connected: connected) } }
      })
    }
    refresh(warn: true)
  }

  func stop() {
    iterators.forEach { IOObjectRelease($0) }; iterators = []
    if let p = port { IONotificationPortDestroy(p) }; port = nil
    observers.forEach { NotificationCenter.default.removeObserver($0) }; observers = []
    devices = [:]
  }

  private func drain(_ it: io_iterator_t, connected: Bool, announce: Bool) {
    while case let s = IOIteratorNext(it), s != 0 {
      defer { IOObjectRelease(s) }
      var id: UInt64 = 0; IORegistryEntryGetRegistryEntryID(s, &id)
      let key = "hid \(id)"
      if connected {
        guard let d = Self.read(s) else { continue }   // no battery reported (the built-in keyboard): not ours
        devices[key] = d
        log.info("event accessory connect announce=\(announce, privacy: .public) kind=\(d.kind.rawValue, privacy: .public) pct=\(d.percent ?? -1, privacy: .public)")
        if announce { shownAt[d.name] = Date(); onWing(AccessoryBattery.wing(name: d.name, kind: d.kind, percent: d.percent, connected: true)) }
      } else if let d = devices.removeValue(forKey: key) {
        log.info("event accessory disconnect kind=\(d.kind.rawValue, privacy: .public)")
        shownAt[d.name] = Date()
        onWing(AccessoryBattery.wing(name: d.name, kind: d.kind, percent: d.percent, connected: false))
      }
    }
  }

  private static func read(_ s: io_service_t) -> Device? {
    func prop(_ k: String) -> Any? { IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
    guard let pct = prop("BatteryPercent") as? Int else { return nil }
    let name = prop("Product") as? String ?? "Accessory"
    return Device(name: name, kind: AccessoryKind(name: name), percent: pct)
  }

  private func controller(_ gc: GCController, connected: Bool) {
    let key = "gc \(ObjectIdentifier(gc).hashValue)", name = gc.vendorName ?? "Controller"
    let pct = gc.battery.map { Int(($0.batteryLevel * 100).rounded()) }
    log.info("event controller \(connected ? "connect" : "disconnect", privacy: .public) pct=\(pct ?? -1, privacy: .public)")
    let last = devices[key]?.percent
    if connected { devices[key] = Device(name: name, kind: .controller, percent: pct) } else { devices.removeValue(forKey: key) }
    onWing(AccessoryBattery.wing(name: name, kind: .controller, percent: connected ? pct : last ?? pct, connected: connected))
  }

  /// Reads every battery again (no change event exists) and warns once when one reaches 10 %.
  func refresh(warn: Bool = true) {
    guard port != nil else { return }
    var it: io_iterator_t = 0
    if IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(Self.service), &it) == KERN_SUCCESS {
      while case let s = IOIteratorNext(it), s != 0 {
        defer { IOObjectRelease(s) }
        var id: UInt64 = 0; IORegistryEntryGetRegistryEntryID(s, &id)
        if let d = Self.read(s) { devices["hid \(id)"] = d }
      }
      IOObjectRelease(it)
    }
    for gc in GCController.controllers() {
      let key = "gc \(ObjectIdentifier(gc).hashValue)"
      devices[key] = Device(name: gc.vendorName ?? "Controller", kind: .controller, percent: gc.battery.map { Int(($0.batteryLevel * 100).rounded()) })
    }
    guard warn else { return }
    for (key, d) in devices.sorted(by: { $0.key < $1.key }) {
      if let p = d.percent, warnings.check(key, percent: p) { onWing(AccessoryBattery.lowWing(name: d.name, kind: d.kind, percent: p)) }
    }
  }
}

// MARK: Microphone / camera in use (CoreAudio + CoreMediaIO property listeners; reads state only, records nothing)

/// Whether another app is using the microphone or a camera, and which app uses the microphone. Pushed by
/// `DeviceIsRunningSomewhere` on the default input device and on every camera, plus CoreAudio's process list (macOS 14:
/// which process runs input). No permission prompt: no audio or video is opened. Our own use (Mirror, song
/// recognition) is left out.
@MainActor final class CaptureSource {
  var onChange: (CaptureState, CaptureState) -> Void = { _, _ in }
  var ownCameraRunning: () -> Bool = { false }
  private(set) var state = CaptureState.idle
  private var audioBlocks: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
  private var cameraBlocks: [(CMIOObjectID, CMIOObjectPropertyAddress, CMIOObjectPropertyListenerBlock)] = []
  private var input = AudioObjectID(kAudioObjectUnknown)
  private(set) var running = false

  private static func addr(_ sel: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
  }
  private static let sys = AudioObjectID(kAudioObjectSystemObject)

  func start() {
    guard !running else { return }
    running = true
    listen(Self.sys, Self.addr(kAudioHardwarePropertyDefaultInputDevice)) { $0.bindInput() }
    listen(Self.sys, Self.addr(kAudioHardwarePropertyProcessObjectList)) { $0.read() }
    bindInput()
    bindCameras()
    log.info("capture listening cameras=\(self.cameraBlocks.count, privacy: .public)")
  }

  func stop() {
    running = false
    for (o, a, b) in audioBlocks { var a = a; AudioObjectRemovePropertyListenerBlock(o, &a, .main, b) }
    for (o, a, b) in cameraBlocks { var a = a; CMIOObjectRemovePropertyListenerBlock(o, &a, .main, b) }
    audioBlocks = []; cameraBlocks = []; input = AudioObjectID(kAudioObjectUnknown)
    state = .idle
  }

  private func listen(_ o: AudioObjectID, _ a: AudioObjectPropertyAddress, _ f: @escaping @MainActor (CaptureSource) -> Void) {
    var a = a
    let b: AudioObjectPropertyListenerBlock = { [weak self] _, _ in MainActor.assumeIsolated { if let self { f(self) } } }
    if AudioObjectAddPropertyListenerBlock(o, &a, .main, b) == noErr { audioBlocks.append((o, a, b)) }
  }

  private func bindInput() {
    var a = Self.addr(kAudioHardwarePropertyDefaultInputDevice), id = AudioObjectID(kAudioObjectUnknown), size = UInt32(4)
    AudioObjectGetPropertyData(Self.sys, &a, 0, nil, &size, &id)
    if id != input {
      audioBlocks.removeAll { o, a, b in
        guard o == input, o != Self.sys else { return false }
        var a = a; AudioObjectRemovePropertyListenerBlock(o, &a, .main, b); return true
      }
      input = id
      if id != kAudioObjectUnknown { listen(id, Self.addr(kAudioDevicePropertyDeviceIsRunningSomewhere)) { $0.read() } }
    }
    read()
  }

  private func bindCameras() {
    let sys = CMIOObjectID(kCMIOObjectSystemObject)
    var a = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
                                      mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal), mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    var size: UInt32 = 0
    guard CMIOObjectGetPropertyDataSize(sys, &a, 0, nil, &size) == noErr else { return }
    var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
    var used: UInt32 = 0
    CMIOObjectGetPropertyData(sys, &a, 0, nil, size, &used, &ids)
    for id in ids {
      var r = Self.cameraRunning
      let b: CMIOObjectPropertyListenerBlock = { [weak self] _, _ in MainActor.assumeIsolated { self?.read() } }
      if CMIOObjectAddPropertyListenerBlock(id, &r, .main, b) == noErr { cameraBlocks.append((id, r, b)) }
    }
  }
  private static let cameraRunning = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                                                               mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard), mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard))

  /// Reads the whole state again on any change (a handful of property reads).
  private func read() {
    guard running else { return }
    var app: String?, mic = false
    var a = Self.addr(kAudioHardwarePropertyProcessObjectList), size: UInt32 = 0
    AudioObjectGetPropertyDataSize(Self.sys, &a, 0, nil, &size)
    var procs = [AudioObjectID](repeating: 0, count: Int(size) / 4)
    AudioObjectGetPropertyData(Self.sys, &a, 0, nil, &size, &procs)
    let me = getpid()
    for p in procs {
      var r = Self.addr(kAudioProcessPropertyIsRunningInput), on: UInt32 = 0, s = UInt32(4)
      guard AudioObjectGetPropertyData(p, &r, 0, nil, &s, &on) == noErr, on != 0 else { continue }
      var pa = Self.addr(kAudioProcessPropertyPID), pid: pid_t = 0; s = UInt32(MemoryLayout<pid_t>.size)
      AudioObjectGetPropertyData(p, &pa, 0, nil, &s, &pid)
      guard pid != me else { continue }
      mic = true
      if app == nil { app = NSRunningApplication(processIdentifier: pid)?.localizedName }
    }
    var camera = false
    for (id, _, _) in cameraBlocks {
      var r = Self.cameraRunning, on: UInt32 = 0, used: UInt32 = 0
      if CMIOObjectGetPropertyData(id, &r, 0, nil, 4, &used, &on) == noErr, on != 0 { camera = true }
    }
    if camera && ownCameraRunning() { camera = false }   // our own Mirror
    let now = CaptureState(mic: mic, camera: camera, app: app), old = state
    guard now != old else { return }
    state = now
    log.info("event capture mic=\(mic, privacy: .public) camera=\(camera, privacy: .public)")
    onChange(old, now)
  }
}

// MARK: iPhone hotspot (NWPathMonitor: reads the path's "expensive" flag; opens no connection)

/// The Mac's internet comes through a metered link: macOS marks a Personal Hotspot (and cellular) path as
/// expensive. Pushed by the system's path monitor; works in the sandbox without the network entitlement, because it
/// only reads the path and never connects.
@MainActor final class HotspotSource {
  var onChange: (Bool) -> Void = { _ in }
  private var monitor: NWPathMonitor?
  private var last: Bool?

  func start() {
    guard monitor == nil else { return }
    let m = NWPathMonitor()
    m.pathUpdateHandler = { [weak self] path in
      let on = path.status == .satisfied && path.isExpensive
      DispatchQueue.main.async { MainActor.assumeIsolated { self?.update(on) } }
    }
    m.start(queue: .main)
    monitor = m
    log.info("hotspot monitor started")
  }

  func stop() { monitor?.cancel(); monitor = nil; last = nil }

  private func update(_ on: Bool) {
    guard on != last else { return }
    last = on
    log.info("event hotspot expensive=\(on, privacy: .public)")
    onChange(on)
  }
}

// MARK: Distributed notifications (Now Playing, Focus candidates, lock/unlock)

@MainActor final class DistributedSource {
  /// Focus has no public change notification. These two undocumented names are what other notch apps
  /// observe; they may not reach a sandboxed app on every macOS version.
  static let focusOn = "_NSDoNotDisturbEnabledNotification", focusOff = "_NSDoNotDisturbDisabledNotification"
  static let music = "com.apple.Music.playerInfo", spotify = "com.spotify.client.PlaybackStateChanged"
  static let locked = "com.apple.screenIsLocked", unlocked = "com.apple.screenIsUnlocked"
  #if DEBUG
  static let probe = "app.notchpod.probe"   // only with -probe YES: the evidence script posts it with a userInfo
  #endif

  /// Other candidates seen in notch apps (behaviour only, no code copied): a Notification Center state change.
  static let focusChanged = "com.apple.notificationcenterui.dndState.changed"

  var onNote: (String, [String: String]?) -> Void = { _, _ in }
  private var observers: [NSObjectProtocol] = []

  func start(probe: Bool) {
    let c = DistributedNotificationCenter.default()
    var names = [Self.music, Self.spotify, Self.focusOn, Self.focusOff, Self.focusChanged, Self.locked, Self.unlocked]
    #if DEBUG
    if probe { names.append(Self.probe) }
    #endif
    for name in names {
      observers.append(c.addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] n in
        // Keep only string values (all we read): a Sendable copy that can hop to the main actor.
        let info = n.userInfo.map { u in u.reduce(into: [String: String]()) { if let k = $1.key as? String { $0[k] = "\($1.value)" } } }
        MainActor.assumeIsolated {
          log.info("event distributed name=\(name, privacy: .public) userInfo-keys=\(info?.count ?? -1, privacy: .public)")
          self?.onNote(name, info)
        }
      })
    }
    log.info("distributed observers=\(names.count, privacy: .public)")
  }

  func stop() { observers.forEach { DistributedNotificationCenter.default().removeObserver($0) }; observers = [] }
}

/// Moves a non-Sendable reference across a queue hop whose target is the main actor (IOBluetooth objects are
/// only touched there).
struct UnsafeTransfer<T>: @unchecked Sendable { let value: T; init(_ v: T) { value = v } }
