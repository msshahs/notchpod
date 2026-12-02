import AppKit
import Carbon.HIToolbox
import NotchpodCore
import SwiftUI

/// Clipboard history. Energy: no polling timer. The pasteboard's `changeCount` (a number, never the content) is
/// compared on events that already wake us: a click anywhere (the Pocket's click monitor), an app switch, the island
/// or the shelf opening, and the ⌃⌥V hot key. Only when it changed are the types read, filtered (passwords and
/// concealed/transient types never stored) and the content read. Cost while idle: 0 wake-ups (measured).
/// Trade-off: two copies in a row with no click or app switch between them keep only the second.
/// macOS 15.4+ paste privacy: reading content may show "Notchpod would like to paste from…". We read only after a
/// real change and show the System Settings path when the user has set it to Deny.
@MainActor final class ClipboardController {
  let app: AppModel
  private let pb = NSPasteboard.general
  private var lastCount: Int
  private var currentApp: NSRunningApplication? = NSWorkspace.shared.frontmostApplication
  private var observer: NSObjectProtocol?
  private var debugPoll: Timer?
  private let folder: URL = {
    let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Notchpod/Clipboard", isDirectory: true)
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
  }()
  private var file: URL { folder.appendingPathComponent("history.json") }
  private var on: Bool { Prefs.shared.clipboardOn }

  init(app: AppModel) { self.app = app; lastCount = NSPasteboard.general.changeCount }

  private var started = false

  func start() {
    if !started { load(); started = true }
    lastCount = pb.changeCount
    if observer == nil {
      observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
        let newApp = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        MainActor.assumeIsolated {
          self?.check(source: self?.currentApp)   // the copy most likely came from the app we're leaving
          self?.currentApp = newApp
        }
      }
    }
    updateAccess()
    #if DEBUG
    // Measurement only (`-clipboardPoll 1`): the polling alternative, to compare wake-ups. Never on by default.
    let poll = UserDefaults.standard.double(forKey: "clipboardPoll")
    if poll > 0, debugPoll == nil {
      let t = Timer(timeInterval: poll, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }   // energy-ok: debug measurement flag only
      RunLoop.main.add(t, forMode: .common); debugPoll = t
    }
    #endif
  }

  func stop() {
    started = false
    if let o = observer { NSWorkspace.shared.notificationCenter.removeObserver(o); observer = nil }
    debugPoll?.invalidate(); debugPoll = nil
  }

  func updateAccess() {
    switch pb.accessBehavior {
    case .alwaysDeny: app.clipboardAccess = .denied
    case .ask: app.clipboardAccess = .ask
    case .alwaysAllow: app.clipboardAccess = .allowed
    default: app.clipboardAccess = .notAsked
    }
  }

  /// Compare the change count; capture if it moved. `source`: the app the copy came from, if known.
  func check(source: NSRunningApplication? = nil) {
    guard on, pb.changeCount != lastCount else { return }
    lastCount = pb.changeCount
    updateAccess()
    guard app.clipboardAccess != .denied else { return }
    let src = source ?? NSWorkspace.shared.frontmostApplication
    let types = (pb.types ?? []).map(\.rawValue)
    guard src?.bundleIdentifier != Bundle.main.bundleIdentifier,   // our own "copy again" isn't news
          ClipPolicy.shouldCapture(types: types, sourceBundleID: src?.bundleIdentifier, ignoredApps: Prefs.shared.clipboardIgnored) else { return }
    guard let item = read(source: src?.localizedName) else { return }
    let dropped = app.clips.add(item, limit: Prefs.shared.clipboardLimit, retention: Prefs.shared.clipboardRetention, now: Date())
    deleteFiles(dropped)
    save()
  }

  private func read(source: String?) -> ClipItem? {
    let now = Date()
    if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
      return ClipItem(kind: .file, text: urls.map(\.path).joined(separator: "\n"), date: now, sourceApp: source)
    }
    if let s = pb.string(forType: .string), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      let t = String(s.prefix(ClipPolicy.maxTextLength))
      return ClipItem(kind: ClipItem.classify(t), text: t, date: now, sourceApp: source)
    }
    if let img = NSImage(pasteboard: pb), let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
       let png = rep.representation(using: .png, properties: [:]), png.count <= 20_000_000 {
      let name = "\(UUID().uuidString).png"
      guard (try? png.write(to: folder.appendingPathComponent(name))) != nil else { return nil }
      return ClipItem(kind: .image, text: "Image \(rep.pixelsWide) × \(rep.pixelsHigh)", imageFile: name, date: now, sourceApp: source)
    }
    return nil
  }

  /// Puts an item back on the pasteboard ("click to copy"). Pasting it is up to the user (⌘V): sending ⌘V to another
  /// app would need Accessibility, which we never ask for.
  func copy(_ c: ClipItem) {
    pb.clearContents()
    switch c.kind {
    case .file: pb.writeObjects(c.text.split(separator: "\n").map { URL(fileURLWithPath: String($0)) as NSURL })
    case .image: if let f = c.imageFile, let img = NSImage(contentsOf: folder.appendingPathComponent(f)) { pb.writeObjects([img]) }
    default: pb.setString(c.text, forType: .string)
    }
    lastCount = pb.changeCount
    // Move it to the top, as a fresh copy would.
    var again = c; again.date = Date()
    app.clips.add(again, limit: Prefs.shared.clipboardLimit, retention: Prefs.shared.clipboardRetention, now: Date())
    save()
  }

  func imageURL(_ c: ClipItem) -> URL? { c.imageFile.map { folder.appendingPathComponent($0) } }
  func pin(_ c: ClipItem) { app.clips.togglePin(c.id); save() }
  func delete(_ c: ClipItem) { if let r = app.clips.remove(c.id) { deleteFiles([r]) }; save() }
  func clear(keepPinned: Bool) { deleteFiles(app.clips.clear(keepPinned: keepPinned)); save() }
  func retrim() { deleteFiles(app.clips.trim(limit: Prefs.shared.clipboardLimit, retention: Prefs.shared.clipboardRetention, now: Date())); save() }

  private func deleteFiles(_ items: [ClipItem]) {
    for f in items.compactMap(\.imageFile) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(f)) }
  }

  private func load() {
    guard let data = try? Data(contentsOf: file), let h = try? JSONDecoder().decode(ClipHistory.self, from: data) else { return }
    app.clips = h
    retrim()
  }

  func save() {
    guard let data = try? JSONEncoder().encode(app.clips) else { return }
    try? data.write(to: file, options: [.atomic, .completeFileProtection])
  }

  /// Clear on quit (option) or when the feature is switched off with "Delete history".
  func wipe() {
    _ = app.clips.clear(keepPinned: false)
    try? FileManager.default.removeItem(at: folder)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  }
}

// MARK: Bottom shelf

/// The clipboard history as a shelf that slides up from the bottom of the screen (NotchNook's model): search, type
/// filters, big cards, click to copy. Esc or a click elsewhere closes it.
@MainActor final class ClipboardShelf: NSObject, NSWindowDelegate {
  private var panel: KeyPanel?
  #if DEBUG
  private let meter = FrameMeter()
  #endif
  let app: AppModel
  let clipboard: ClipboardController
  var openSettings: () -> Void = {}
  static let height: CGFloat = 330

  init(app: AppModel, clipboard: ClipboardController) { self.app = app; self.clipboard = clipboard }

  var isShown: Bool { panel?.isVisible == true }

  func toggle() { isShown ? hide() : show() }

  func show() {
    clipboard.check()
    let p = NSEvent.mouseLocation   // energy-ok: read once, on the user's shortcut
    let screen = NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.screens[0]
    let v = screen.visibleFrame
    let frame = CGRect(x: v.minX + 12, y: v.minY + 12, width: v.width - 24, height: Self.height)
    prepare(frame)
    guard let panel, let layer = panel.contentView?.layer else { return }
    panel.setFrame(frame, display: true)
    panel.alphaValue = 1
    panel.makeKeyAndOrderFront(nil)
    #if DEBUG
    if let v = panel.contentView { meter.begin("clipboard-shelf", on: v, for: 0.4, target: frame) { [weak panel] in
      guard let panel, let l = panel.contentView?.layer?.presentation() else { return nil }
      return panel.frame.offsetBy(dx: 0, dy: CGFloat((l.value(forKeyPath: "transform.translation.y") as? Double) ?? 0))
    } }
    #endif
    // Core Animation in the render server: the window doesn't move, its content slides up and fades in.
    let rm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 0; fade.toValue = 1
    var anims: [CAAnimation] = [fade]
    if !rm {
      let spring = CASpringAnimation(perceptualDuration: 0.3, bounce: 0.1)
      spring.keyPath = "transform.translation.y"; spring.fromValue = -36; spring.toValue = 0
      spring.duration = spring.settlingDuration
      anims.append(spring)
    }
    let g = CAAnimationGroup(); g.animations = anims; g.duration = rm ? 0.15 : 0.3
    g.timingFunction = CAMediaTimingFunction(name: .easeOut)
    g.preferredFrameRateRange = IslandRootView.rate
    layer.add(g, forKey: "show")
  }

  /// Builds the panel on the first ⌃⌥V and keeps it (building it at launch cost ~5 MB for people who never open it).
  private func prepare(_ f: CGRect) {
    guard panel == nil else { return }
    let pn = KeyPanel(contentRect: f, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    pn.level = .popUpMenu; pn.backgroundColor = .clear; pn.isOpaque = false; pn.hasShadow = true
    pn.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    pn.isReleasedWhenClosed = false; pn.appearance = NSAppearance(named: .darkAqua); pn.delegate = self
    pn.onEscape = { [weak self] in self?.hide() }
    let host = NSHostingView(rootView: ClipboardShelfView(app: app, imageURL: { [weak self] in self?.clipboard.imageURL($0) },
      copy: { [weak self] c in self?.clipboard.copy(c); self?.hide() }, pin: { [weak self] in self?.clipboard.pin($0) },
      delete: { [weak self] in self?.clipboard.delete($0) }, clear: { [weak self] in self?.clipboard.clear(keepPinned: $0) },
      settings: { [weak self] in self?.hide(); self?.openSettings() }))
    host.wantsLayer = true
    pn.contentView = host
    panel = pn
  }

  func hide() {
    guard let panel, panel.isVisible else { return }
    NSAnimationContext.runAnimationGroup({ c in c.duration = 0.12; panel.animator().alphaValue = 0 }) { MainActor.assumeIsolated { panel.orderOut(nil) } }
  }

  nonisolated func windowDidResignKey(_ n: Notification) { MainActor.assumeIsolated { hide() } }
}

/// A borderless panel that can take keyboard focus (search) without activating the app; Esc closes it.
final class KeyPanel: NSPanel {
  var onEscape: () -> Void = {}
  override var canBecomeKey: Bool { true }
  override func cancelOperation(_ sender: Any?) { onEscape() }
}

struct ClipboardShelfView: View {
  @Bindable var app: AppModel
  var imageURL: (ClipItem) -> URL? = { _ in nil }
  var copy: (ClipItem) -> Void = { _ in }
  var pin: (ClipItem) -> Void = { _ in }
  var delete: (ClipItem) -> Void = { _ in }
  var clear: (Bool) -> Void = { _ in }
  var settings: () -> Void = {}
  @FocusState private var searching: Bool

  var body: some View {
    let items = app.clips.filtered(query: app.clipQuery, kind: app.clipKind, pinnedOnly: app.clipPinnedOnly)
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 10) {
        HStack(spacing: 6) {
          Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.5))
          TextField("Search clipboard", text: $app.clipQuery).textFieldStyle(.plain).focused($searching)
        }
        .font(.system(size: 13)).padding(.horizontal, 10).frame(width: 240, height: 30)
        .background(Capsule().fill(.white.opacity(0.08)))
        chip("All", nil, on: app.clipKind == nil && !app.clipPinnedOnly) { app.clipKind = nil; app.clipPinnedOnly = false }
        chip("★", nil, on: app.clipPinnedOnly) { app.clipPinnedOnly.toggle(); app.clipKind = nil }
        ForEach(ClipItem.Kind.allCases, id: \.self) { k in
          chip(k.title, k.symbol, on: app.clipKind == k) { app.clipKind = k; app.clipPinnedOnly = false }
        }
        Spacer()
        if app.clipboardAccess == .ask {
          Label("macOS asks each time: set Notchpod to Allow in Privacy › Paste from Other Apps", systemImage: "hand.raised.fill")
            .font(.system(size: 11)).foregroundStyle(.orange).lineLimit(1)
        }
        Menu {
          Button("Clear History (keeps ★)") { clear(true) }
          Button("Clear Everything", role: .destructive) { clear(false) }
          Divider()
          Button("Clipboard Settings…", action: settings)
        } label: { Image(systemName: "ellipsis.circle.fill").font(.system(size: 18)) }
          .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Clipboard menu")
      }
      if items.isEmpty {
        VStack(spacing: 8) {
          Image(systemName: app.clipboardAccess == .denied ? "hand.raised.slash" : "doc.on.clipboard").font(.system(size: 30, weight: .medium))
          Text(app.clipboardAccess == .denied ? "Paste access is set to Deny for Notchpod in System Settings › Privacy & Security."
               : app.clips.items.isEmpty ? "Copy something to start your clipboard history." : "Nothing matches.")
            .font(.system(size: 13))
        }
        .foregroundStyle(.white.opacity(0.6)).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView(.horizontal, showsIndicators: false) {
          LazyHStack(spacing: 12) {
            ForEach(items) { c in ClipCard(item: c, image: imageURL(c), copy: copy, pin: pin, delete: delete) }
          }
          .padding(.bottom, 2)
        }
      }
    }
    .padding(16)
    .foregroundStyle(.white)
    .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.black.opacity(0.92)))
    .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 1))
    .environment(\.colorScheme, .dark)
    .onAppear { searching = true }
  }

  private func chip(_ t: String, _ s: String?, on: Bool, _ a: @escaping () -> Void) -> some View {
    Button(action: a) {
      HStack(spacing: 4) {
        if let s { Image(systemName: s).font(.system(size: 10, weight: .semibold)) }
        Text(t).font(.system(size: 12, weight: .semibold))
      }
      .padding(.horizontal, 10).frame(height: 26)
      .background(Capsule().fill(on ? AnyShapeStyle(Brand.accent) : AnyShapeStyle(.white.opacity(0.08))))
      .foregroundStyle(on ? Brand.onAccent : .white.opacity(0.85))
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
  }
}

struct ClipCard: View {
  let item: ClipItem
  var image: URL?
  var copy: (ClipItem) -> Void = { _ in }
  var pin: (ClipItem) -> Void = { _ in }
  var delete: (ClipItem) -> Void = { _ in }
  @State private var hover = false

  var color: Color {
    switch item.kind { case .text: Color(hex: 0x3A7BFF); case .link: Color(hex: 0x22B07D); case .color: Color(hex: 0x8E5CF6); case .image: Color(hex: 0xF08A24); case .file: Color(hex: 0x6B7280) }
  }

  var body: some View {
    Button { copy(item) } label: {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 6) {
          Image(systemName: item.kind.symbol).font(.system(size: 11, weight: .bold))
          VStack(alignment: .leading, spacing: 0) {
            Text(item.kind.title.dropLast(item.kind == .text ? 0 : 1)).font(.system(size: 12, weight: .bold))
            Text(ageLabel(item.date, now: Date()) + (item.sourceApp.map { " · \($0)" } ?? "")).font(.system(size: 10)).opacity(0.85).lineLimit(1)
          }
          Spacer()
          if item.pinned { Image(systemName: "star.fill").font(.system(size: 11)) }
        }
        .padding(.horizontal, 12).frame(height: 44)
        .background(color)
        preview.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        Text(footer).font(.system(size: 10)).foregroundStyle(.white.opacity(0.5)).padding(.horizontal, 12).padding(.bottom, 9)
      }
      .frame(width: 210, height: 240)
      .background(Color(hex: 0x1B1C20))
      .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(hover ? Brand.accent : .white.opacity(0.08), lineWidth: hover ? 2 : 1))
      .scaleEffect(hover ? 1.015 : 1)
      .animation(.spring(duration: 0.18), value: hover)
    }
    .buttonStyle(.plain)
    .onHover { hover = $0 }
    .contextMenu {
      Button("Copy") { copy(item) }
      Button(item.pinned ? "Unpin" : "Pin ★") { pin(item) }
      Divider()
      Button("Delete", role: .destructive) { delete(item) }
    }
    .accessibilityLabel("\(item.kind.title): \(item.text.prefix(80)). Copies on click.")
  }

  @ViewBuilder private var preview: some View {
    switch item.kind {
    case .color:
      if let hex = UInt32(item.text.dropFirst(), radix: 16), item.text.count == 7 {
        VStack(alignment: .leading, spacing: 8) {
          RoundedRectangle(cornerRadius: 10).fill(Color(hex: hex)).frame(height: 90)
          Text(item.text.uppercased()).font(.system(size: 15, weight: .semibold, design: .monospaced))
        }
      } else { Text(item.text).font(.system(size: 15, weight: .semibold, design: .monospaced)) }
    case .image:
      if let image, let img = NSImage(contentsOf: image) {
        Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else { Image(systemName: "photo").font(.system(size: 34)).frame(maxWidth: .infinity, maxHeight: .infinity) }
    case .link:
      VStack(alignment: .leading, spacing: 4) {
        Text(URL(string: item.text)?.host() ?? "").font(.system(size: 14, weight: .semibold)).lineLimit(1)
        Text(item.text).font(.system(size: 11)).foregroundStyle(.white.opacity(0.7)).lineLimit(5)
      }
    case .file:
      VStack(alignment: .leading, spacing: 4) {
        ForEach(item.text.split(separator: "\n").prefix(5), id: \.self) { p in
          Label((p as NSString).lastPathComponent, systemImage: "doc").font(.system(size: 11.5)).lineLimit(1)
        }
      }
    case .text:
      Text(item.trimmedText).font(.system(size: 12.5)).lineLimit(9)
    }
  }

  private var footer: String {
    switch item.kind {
    case .text, .link: "\(item.text.count) characters"
    case .file: { let n = item.text.split(separator: "\n").count; return n == 1 ? "1 file" : "\(n) files" }()
    case .image: item.text
    case .color: "Colour"
    }
  }
}

// MARK: Global hot key (Carbon RegisterEventHotKey: works in the sandbox, no Accessibility, no key monitoring)

@MainActor final class HotKey {
  private var ref: EventHotKeyRef?
  private var handler: EventHandlerRef?
  private static var action: (() -> Void)?

  /// ⌃⌥V by default.
  func register(keyCode: UInt32 = UInt32(kVK_ANSI_V), modifiers: UInt32 = UInt32(optionKey | controlKey), action: @escaping () -> Void) {
    unregister()
    Self.action = action
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
      DispatchQueue.main.async { MainActor.assumeIsolated { HotKey.action?() } }
      return noErr
    }, 1, &spec, nil, &handler)
    let id = EventHotKeyID(signature: OSType(fourCC("NtPd")), id: 1)
    let status = RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref)
    log.info("hotkey register status=\(status, privacy: .public)")
  }

  func unregister() {
    if let ref { UnregisterEventHotKey(ref) }
    if let handler { RemoveEventHandler(handler) }
    ref = nil; handler = nil
  }
}
