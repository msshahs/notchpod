import AppKit
import AVFoundation
import NotchpodCore
import SwiftUI

// MARK: - Downloads

/// Watches one folder the user granted (a security-scoped bookmark, asked when the feature is switched on) with
/// FSEvents: 1 s latency, so at most one scan a second while something is written there, nothing otherwise.
@MainActor final class DownloadsWatcher {
  private let app: AppModel
  var onFinished: (String) -> Void = { _ in }
  var onChange: () -> Void = {}
  private var folder: URL?
  private var stream: FSEventStreamRef?
  private var tracker = DownloadTracker()
  private var plainFiles: Set<String>?   // nil until the first listing, so files already there never pop up
  private let key = "downloadsBookmark"

  init(app: AppModel) { self.app = app }

  func update(on: Bool) {
    if on { start() } else { stop() }
  }

  private func start() {
    guard stream == nil else { return }
    guard let url = resolve() else { app.downloadsFolder = nil; return }
    folder = url
    app.downloadsFolder = url.lastPathComponent
    var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
    let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
      guard let info else { return }
      let me = Unmanaged<DownloadsWatcher>.fromOpaque(info).takeUnretainedValue()
      MainActor.assumeIsolated { me.scan() }   // the stream's queue is the main queue
    }
    guard let s = FSEventStreamCreate(nil, callback, &ctx, [url.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3,
                                      FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents)) else { return }
    FSEventStreamSetDispatchQueue(s, .main)
    FSEventStreamStart(s)
    stream = s
    log.info("downloads watching")
    scan()
  }

  func stop() {
    if let s = stream { FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s) }
    stream = nil
    folder?.stopAccessingSecurityScopedResource(); folder = nil
    tracker = DownloadTracker(); plainFiles = nil
    if !app.downloads.isEmpty { app.downloads = []; onChange() }
  }

  /// Asks for the folder (pre-set to ~/Downloads). False if cancelled.
  func ask() -> Bool {
    let open = NSOpenPanel()
    open.directoryURL = URL(fileURLWithPath: realHome).appendingPathComponent("Downloads")
    open.canChooseDirectories = true; open.canChooseFiles = false; open.allowsMultipleSelection = false
    open.prompt = "Allow"
    open.message = "Allow Notchpod to see downloads in progress in this folder. It only reads file names and sizes, never their contents."
    NSApp.activate()
    guard open.runModal() == .OK, let url = open.url, let data = try? url.bookmarkData(options: [.withSecurityScope]) else { return false }
    UserDefaults.standard.set(data, forKey: key)
    stop(); start()
    return true
  }
  var granted: Bool { UserDefaults.standard.data(forKey: key) != nil }
  func forget() { stop(); UserDefaults.standard.removeObject(forKey: key); app.downloadsFolder = nil }

  private func resolve() -> URL? {
    guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
    var stale = false
    guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], bookmarkDataIsStale: &stale),
          url.startAccessingSecurityScopedResource() else { return nil }
    if stale, let fresh = try? url.bookmarkData(options: [.withSecurityScope]) { UserDefaults.standard.set(fresh, forKey: key) }
    return url
  }

  /// Top level only: names and sizes of in-progress entries (Safari's `.download` package: its files, and the total
  /// from its Info.plist when present).
  private func scan() {
    guard let folder else { return }
    let fm = FileManager.default
    let all = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
    let names = all.filter { DownloadName.final($0) != nil }.prefix(20)
    let entries = names.map { n -> DownloadTracker.Entry in
      let u = folder.appendingPathComponent(n)
      var dir: ObjCBool = false
      fm.fileExists(atPath: u.path, isDirectory: &dir)
      guard dir.boolValue else { return .init(file: n, bytes: (try? fm.attributesOfItem(atPath: u.path)[.size] as? Int64) ?? 0) }
      let inside = (try? fm.contentsOfDirectory(at: u, includingPropertiesForKeys: [.fileSizeKey])) ?? []
      let bytes = inside.prefix(20).reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
      let plist = NSDictionary(contentsOf: u.appendingPathComponent("Info.plist"))
      let total = (plist?["DownloadEntryProgressTotalToLoad"] as? NSNumber)?.int64Value
      return .init(file: n, bytes: bytes, total: total.flatMap { $0 > 0 ? $0 : nil })
    }
    let finished = tracker.update(Array(entries), now: Date())
    if app.downloads != tracker.items { app.downloads = tracker.items; onChange() }
    var shown = Set<String>()
    for f in finished where fm.fileExists(atPath: folder.appendingPathComponent(f).path) { onFinished(f); shown.insert(f) }   // gone without a file = cancelled
    let plain = Set(all.filter { DownloadName.final($0) == nil && !$0.hasPrefix(".") })
    if let before = plainFiles {
      for f in DownloadName.arrived(previous: before, current: plain).prefix(3) where !shown.contains(f) { onFinished(f) }
    }
    plainFiles = plain
  }

  /// The real home folder (the sandbox's NSHomeDirectory is the container).
  private var realHome: String { getpwuid(getuid()).flatMap { String(validatingCString: $0.pointee.pw_dir) } ?? NSHomeDirectory() }
}

struct DownloadsWidget: View {
  let app: AppModel
  let actions: Actions
  var body: some View {
    if !Prefs.shared.downloadsOn && app.downloads.isEmpty {
      Offer(symbol: "arrow.down.circle", title: "Downloads", text: "See downloads from any browser grow here.", button: "Turn On", action: actions.enableDownloads)
    } else {
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Label("Downloads", systemImage: "arrow.down.circle.fill").font(.system(size: 12, weight: .semibold))
          Spacer()
          if let f = app.downloadsFolder { Text(f).font(.system(size: 10, weight: .semibold)) }
        }
        .foregroundStyle(Brand.islandSecondary)
        if app.downloads.isEmpty {
          Text(app.downloadsFolder == nil ? "Allow the folder in Settings › Downloads." : "Nothing downloading right now.")
            .font(.system(size: 11)).foregroundStyle(Brand.islandSecondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
          ScrollView(.vertical) { LazyVStack(spacing: 8) { ForEach(app.downloads) { DownloadRow(d: $0) } } }
        }
      }
    }
  }
}

struct DownloadRow: View {
  let d: DownloadItem
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) {
        Image(nsImage: FileIcons.icon(for: URL(fileURLWithPath: "/x/\(d.name)"))).resizable().frame(width: 18, height: 18)
        Text(d.name).font(.system(size: 11.5, weight: .semibold)).lineLimit(1).truncationMode(.middle)
        Spacer(minLength: 2)
        if let f = d.fraction { Text("\(Int(f * 100)) %").font(.system(size: 10.5, weight: .semibold).monospacedDigit()) }
      }
      Capsule().fill(.white.opacity(0.14)).frame(height: 4)
        .overlay(alignment: .leading) {
          GeometryReader { g in Capsule().fill(Brand.accent).frame(width: g.size.width * (d.fraction ?? 0.35)).opacity(d.fraction == nil ? 0.55 : 1) }
        }
        .animation(.smooth(duration: 0.6), value: d.bytes)
      Text(sizeLine).font(.system(size: 10).monospacedDigit()).foregroundStyle(Brand.islandSecondary).lineLimit(1)
    }
    .accessibilityElement(children: .combine)
  }
  private var sizeLine: String {
    (d.total.map { "\(byteText(d.bytes)) of \(byteText($0))" } ?? byteText(d.bytes)) + (d.rate > 1000 ? " · \(byteText(Int64(d.rate)))/s" : "")
  }
}

// MARK: - Camera mirror

/// The camera runs only while the open island shows the Mirror card (the live island, never a Settings preview), and
/// only after the user turned Mirror on (that is when macOS asks for the camera).
@MainActor final class MirrorCamera {
  static let shared = MirrorCamera()
  let session = AVCaptureSession()
  private let queue = DispatchQueue(label: "app.notchpod.mirror")

  static var access: AppModel.Access {
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .authorized: .allowed; case .denied, .restricted: .denied; default: .notAsked
    }
  }
  static func ask(_ done: @escaping @MainActor (Bool) -> Void) {
    AVCaptureDevice.requestAccess(for: .video) { ok in Task { @MainActor in done(ok) } }
  }

  /// Edge Light is on in Control Center (macOS 26.2+; read-only for apps).
  static var edgeLightOn: Bool { if #available(macOS 26.2, *) { AVCaptureDevice.isEdgeLightEnabled } else { false } }

  private(set) var isRunning = false   // the in-use indicator leaves our own camera out
  func run(_ on: Bool) {
    guard Self.access == .allowed else { isRunning = false; return }
    isRunning = on
    let s = UnsafeTransfer(session)
    // Configure and start/stop on the session's own queue (both block). The input is added on the first start that
    // finds a camera, and again later if it wasn't there yet (1.0 marked it configured even when adding failed).
    queue.async {
      let session = s.value
      if on && session.inputs.isEmpty, let d = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: d), session.canAddInput(input) {
        session.beginConfiguration(); session.sessionPreset = .medium; session.addInput(input); session.commitConfiguration()
      }
      if on && session.inputs.isEmpty { log.error("mirror: no camera input"); return }
      on ? session.startRunning() : session.stopRunning()
    }
    log.info("mirror camera \(on ? "on" : "off", privacy: .public)")
  }
}

struct MirrorPreview: NSViewRepresentable {
  func makeNSView(context: Context) -> NSView {
    let v = NSView(); v.wantsLayer = true
    let l = AVCaptureVideoPreviewLayer(session: MirrorCamera.shared.session)
    l.videoGravity = .resizeAspectFill
    l.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
    l.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1))   // a mirror, not a camera
    v.layer?.addSublayer(l)
    return v
  }
  func updateNSView(_ v: NSView, context: Context) { v.layer?.sublayers?.first?.frame = v.bounds }
}

struct MirrorWidget: View {
  let app: AppModel
  let actions: Actions
  @Environment(\.islandOpen) private var open
  @Environment(\.liveIsland) private var live
  var body: some View {
    if !Prefs.shared.mirrorOn {
      Offer(symbol: "camera", title: "Mirror", text: "Check yourself before a call.", button: "Turn On", action: actions.enableMirror)
    } else if app.cameraAccess == .denied {
      Offer(symbol: "camera.fill", title: "Camera is off", text: "Allow camera in System Settings.", button: "Open Settings") { AppDelegate.openPrivacy("Privacy_Camera") }
    } else if app.cameraAccess != .allowed {
      // Mirror on but never asked (or the answer was reset): ask now instead of a black card.
      Offer(symbol: "camera", title: "Mirror", text: "Notchpod needs the camera for the mirror.", button: "Allow Camera", action: actions.enableMirror)
    } else if live {
      let p = Prefs.shared
      Group {
        if app.mirrorShown {
          MirrorPreview()
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(alignment: .topTrailing) { eye("eye.slash", "Hide camera") }
            .overlay(alignment: .bottom) { if showTip { edgeTip } }
            .accessibilityLabel("Camera mirror")
        } else {
          Offer(symbol: "video.slash", title: "Camera hidden", text: "Shown only when you ask.", button: "Show camera") { toggle() }
        }
      }
      .onAppear { if open { app.mirrorShown = p.mirrorStart.shownOnOpen(lastShown: p.mirrorLastShown) }; run() }
      .onChange(of: open) { _, o in
        if o { app.mirrorShown = p.mirrorStart.shownOnOpen(lastShown: p.mirrorLastShown) } else if showTip { p.mirrorTipSeen = true }
        run()
      }
      .onChange(of: app.mirrorShown) { run() }
      .onDisappear { MirrorCamera.shared.run(false) }
    } else {
      // Previews, the tour and snapshots: a drawn stand-in (the camera never runs outside the live island).
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .fill(LinearGradient(colors: [Color(hex: 0x4A3F6B), Color(hex: 0x1E2540)], startPoint: .top, endPoint: .bottom))
        .overlay(Image(systemName: "person.fill").font(.system(size: 56)).foregroundStyle(.white.opacity(0.35)).offset(y: 14).clipped())
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityLabel("Camera mirror preview")
    }
  }
}

extension MirrorWidget {
  private func run() { MirrorCamera.shared.run(MirrorStart.cameraRuns(open: open, shown: app.mirrorShown)) }
  private func toggle() { app.mirrorShown.toggle(); Prefs.shared.mirrorLastShown = app.mirrorShown }
  private func eye(_ symbol: String, _ label: String) -> some View {
    Button { toggle() } label: {
      Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
        .frame(width: 24, height: 24).background(Circle().fill(.black.opacity(0.45)))
    }
    .buttonStyle(.plain).padding(6).help(label).accessibilityLabel(label)
  }
  /// macOS 26's Edge Light (Control Center › Video Effects) lights the screen edges for any app using the camera; apps
  /// can read whether it's on but not turn it off, so the first time it's on we say where to switch it off.
  private var showTip: Bool { !Prefs.shared.mirrorTipSeen && MirrorCamera.edgeLightOn }
  private var edgeTip: some View {
    Button { AVCaptureDevice.showSystemUserInterface(.videoEffects); Prefs.shared.mirrorTipSeen = true } label: {
      Text("The glow on your screen edges is macOS Edge Light: turn it off for Notchpod in Video Effects.")
        .font(.system(size: 9.5, weight: .medium)).foregroundStyle(.white).multilineTextAlignment(.center).lineLimit(2)
        .padding(.horizontal, 8).padding(.vertical, 4).background(Capsule().fill(.black.opacity(0.6)))
    }
    .buttonStyle(.plain).padding(6).accessibilityHint("Opens Video Effects")
  }
}

extension EnvironmentValues {
  /// The real island on screen (not a Settings preview or the tour): the only place the camera may run.
  @Entry var liveIsland = false
}

// MARK: - Settings pages

struct DownloadsPane: View {
  let app: AppDelegate
  @Bindable var prefs = Prefs.shared
  var body: some View {
    Form {
      Section("Downloads") {
        Row(title: "Show downloads in the notch", info: "Safari, Chrome, Edge, Brave, Arc, Firefox and Opera all write a temporary file while they download. Notchpod watches the folder you allow for those names and their size (never the contents), with a file-system watcher that wakes it only when something in that folder changes.") {
          Toggle("", isOn: Binding(get: { prefs.downloadsOn }, set: { on in
            if on && !app.downloads.granted { guard app.downloads.ask() else { return } }
            prefs.downloadsOn = on
          })).labelsHidden().toggleStyle(PodSwitch())
        }
        LabeledContent("Folder") {
          HStack {
            Text(app.model.downloadsFolder ?? "Not allowed yet").foregroundStyle(.secondary)
            Button("Change…") { if app.downloads.ask() { prefs.downloadsOn = true } }
          }
        }
        Row(title: "Pop-up when a download finishes") { Toggle("", isOn: $prefs.downloadsDoneWing).labelsHidden().toggleStyle(PodSwitch()) }
          .disabled(!prefs.downloadsOn)
        Row(title: "In the island", info: "Progress also shows beside the closed notch while something downloads.") {
          Button(prefs.layout.contains(.downloads) ? "In your layout" : "Add to Layout") { prefs.layout.add(.downloads) }
            .disabled(prefs.layout.contains(.downloads) || !prefs.layout.canAdd)
        }
      }
      Section {
        Text("Size and speed for every browser; a percentage only where the browser says the total (Safari).").foregroundStyle(.secondary)
      } header: { Text("What you see") }
    }
  }
}

