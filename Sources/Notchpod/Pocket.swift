import AppKit
import NotchpodCore
import SwiftUI

/// Watches clicks and file drags anywhere, with mouse-only global monitors (no permission, no Accessibility):
/// - one `leftMouseDown` monitor while Pocket or Clipboard is on (one callback per click, nothing while idle);
/// - during a drag, temporary `leftMouseDragged`/`leftMouseUp` monitors; once the drag pasteboard holds files,
///   a 60 Hz pointer read until the button is released (Daisywheel's pattern) feeds the shake detector.
@MainActor final class PointerWatcher {
  var onClick: () -> Void = {}
  var onShake: (CGPoint) -> Void = { _ in }
  var onFileDragEnded: () -> Void = {}
  var shakeEnabled = false
  var sensitivity: ShakeDetector.Sensitivity = .normal

  private var down: Any?
  private var temp: [Any] = []
  private var poll: Timer?
  private var startCount = 0
  private var detector = ShakeDetector()
  private let drag = NSPasteboard(name: .drag)
  private static let fileTypes: Set<NSPasteboard.PasteboardType> = [.fileURL, NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-url")]

  /// Installs or removes the click monitor.
  func update(needed: Bool) {
    if needed, down == nil {
      down = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in   // energy-ok: one callback per click, never while idle
        MainActor.assumeIsolated { self?.click() }
      }
      log.info("pointer: click monitor installed=\(self.down != nil, privacy: .public)")
    } else if !needed, let d = down {
      NSEvent.removeMonitor(d); down = nil; stop()
    }
  }

  private func click() {
    onClick()
    guard shakeEnabled, temp.isEmpty else { return }
    startCount = drag.changeCount
    temp = [
      NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] _ in MainActor.assumeIsolated { self?.dragged() } },   // energy-ok: only while the button is held
      NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in MainActor.assumeIsolated { self?.stop() } },   // energy-ok: removed at release
    ].compactMap { $0 }
  }

  private func dragged() {
    guard poll == nil, drag.changeCount != startCount, !Set(drag.types ?? []).isDisjoint(with: Self.fileTypes) else { return }
    // Reads pasteboard types only, never contents. A file drag is under way: follow the pointer until release.
    detector = ShakeDetector(sensitivity: sensitivity)
    let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.sample() } }   // energy-ok: only during a file drag
    t.tolerance = 0.004
    RunLoop.main.add(t, forMode: .common)
    poll = t
  }

  private func sample() {
    guard NSEvent.pressedMouseButtons & 1 != 0 else { stop(); onFileDragEnded(); return }
    let p = NSEvent.mouseLocation   // energy-ok: read only during a file drag
    if detector.feed(x: p.x, t: ProcessInfo.processInfo.systemUptime) { onShake(p) }
  }

  private func stop() {
    temp.forEach(NSEvent.removeMonitor); temp = []
    poll?.invalidate(); poll = nil
  }
}

// MARK: Pocket

@MainActor @Observable final class PocketModel {
  var files: [URL] = []
  var targeted = false
  var status: String?
  var busy = false   // converting: the buttons wait
}

/// A small floating shelf that opens under the pointer after a shake during a file drag. Drop the files in, then
/// keep them on the shelf, AirDrop them or convert them; drag them out again. Closes with ✕ or when left empty.
@MainActor final class PocketController {
  let model = PocketModel()
  private var panel: NSPanel?
  var actions: PocketActions

  struct PocketActions {
    var keep: ([URL]) -> Void
    var airdrop: ([URL]) -> Void
    var convert: ([URL], ConvertFormat) -> Void
  }

  init(actions: PocketActions) { self.actions = actions }

  static let size = CGSize(width: 300, height: 200)

  func show(at p: CGPoint) {
    let screen = NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.screens.first
    var origin = CGPoint(x: p.x - Self.size.width / 2, y: p.y - Self.size.height - 24)
    if let v = screen?.visibleFrame {
      origin.x = min(max(origin.x, v.minX + 8), v.maxX - Self.size.width - 8)
      origin.y = min(max(origin.y, v.minY + 8), v.maxY - Self.size.height - 8)
    }
    makePanel(origin)
    panel?.setFrameOrigin(origin)
    panel?.alphaValue = 0
    panel?.orderFrontRegardless()
    NSAnimationContext.runAnimationGroup { $0.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.12 : 0.18; panel?.animator().alphaValue = 1 }
    if Prefs.shared.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
    log.info("pocket shown")
  }

  @discardableResult func makePanel(_ origin: CGPoint) -> NSPanel {
    if panel == nil {
      // Takes clicks and Esc without activating the app (KeyPanel); no window drag by background, so a click or a file
      // dragged out of the Pocket is never taken for a window move.
      let pn = KeyPanel(contentRect: CGRect(origin: origin, size: Self.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
      pn.level = .popUpMenu; pn.isFloatingPanel = true; pn.backgroundColor = .clear; pn.isOpaque = false; pn.hasShadow = true
      pn.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
      pn.isReleasedWhenClosed = false; pn.appearance = NSAppearance(named: .darkAqua)
      pn.onEscape = { [weak self] in self?.close() }
      let drop = PocketDropView(model: model) { [weak self] urls in self?.add(urls) }
      let host = ContentHost(rootView: PocketView(model: model, close: { [weak self] in self?.close() },
                                                    keep: { [weak self] in self?.keep() }, airdrop: { [weak self] in self?.airdrop() },
                                                    convert: { [weak self] f in self?.convert(f) }))
      host.frame = CGRect(origin: .zero, size: Self.size); host.autoresizingMask = [.width, .height]
      drop.frame = host.frame; drop.autoresizingMask = [.width, .height]
      drop.addSubview(host)
      pn.contentView = drop
      panel = pn
    }
    return panel!
  }

  /// The drag ended: an empty Pocket goes away (the user dropped somewhere else). Not while the drag is over it: the
  /// button comes up before the drop arrives, and closing then lost the drop.
  func dragEnded() { if model.files.isEmpty && !model.targeted { close() } }

  func add(_ urls: [URL]) { model.files += urls.filter { !model.files.contains($0) }; model.status = nil }
  func close() { panel?.orderOut(nil); model.files = []; model.status = nil; model.busy = false }
  /// Out of the way while a system panel (folder access) is up; the files stay.
  func hide() { panel?.orderOut(nil) }
  func reshow() { if !model.files.isEmpty { panel?.orderFrontRegardless() } }
  private func keep() { actions.keep(model.files); close() }
  /// The AirDrop picker opens where the Pocket floats (pop-up level): the Pocket hands the files over and closes.
  private func airdrop() { let f = model.files; close(); actions.airdrop(f) }
  private func convert(_ f: ConvertFormat) { actions.convert(model.files.filter(ConvertFormat.canConvert), f) }
}

/// The Pocket's window content view: takes the dropped files (AppKit drag destination, so any app's file drag works).
final class PocketDropView: NSView {
  let model: PocketModel
  let onDrop: ([URL]) -> Void
  init(model: PocketModel, onDrop: @escaping ([URL]) -> Void) {
    self.model = model; self.onDrop = onDrop
    super.init(frame: .zero)
    registerForDraggedTypes([.fileURL])
  }
  required init?(coder: NSCoder) { fatalError() }
  override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { MainActor.assumeIsolated { model.targeted = true }; return .copy }
  override func draggingExited(_ s: NSDraggingInfo?) { MainActor.assumeIsolated { model.targeted = false } }
  override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
    let urls = s.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    MainActor.assumeIsolated { model.targeted = false }
    guard !urls.isEmpty else { return false }
    onDrop(urls)
    return true
  }
}

struct PocketView: View {
  let model: PocketModel
  var close: () -> Void = {}
  var keep: () -> Void = {}
  var airdrop: () -> Void = {}
  var convert: (ConvertFormat) -> Void = { _ in }
  @Environment(\.demoClock) private var demo

  var body: some View {
    VStack(spacing: 8) {
      HStack {
        Image(systemName: "hand.raised.fingers.spread.fill").foregroundStyle(Brand.accent)
        Text(model.files.isEmpty ? "Pocket" : "\(model.files.count) in Pocket").font(.system(size: 13, weight: .semibold))
        Spacer()
        IslandIconButton(symbol: "xmark", size: 22, label: "Close Pocket", action: close)
      }
      if model.files.isEmpty {
        VStack(spacing: 6) {
          Image(systemName: "arrow.down.to.line").font(.system(size: 22, weight: .semibold))
          Text("Drop here").font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(model.targeted ? Brand.accent : .white.opacity(0.75))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(model.targeted ? Brand.accent.opacity(0.12) : .white.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
          .strokeBorder(model.targeted ? Brand.accent : .white.opacity(0.25), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
      } else {
        FitRow(items: model.files.map(PocketFile.init), itemWidth: 56) { pf in
          let u = pf.url
          Group {
              VStack(spacing: 3) {
                Image(nsImage: FileIcons.icon(for: u)).resizable().frame(width: 40, height: 40)
                Text(u.lastPathComponent).font(.system(size: 9.5)).lineLimit(1).truncationMode(.middle).frame(maxWidth: 56)
                  .foregroundStyle(.white.opacity(0.7))
              }
              .onDrag { NSItemProvider(contentsOf: u) ?? NSItemProvider() }
          }
        }
        .frame(maxHeight: .infinity)
        if let s = model.status { Text(s).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.7)).lineLimit(1) }
        HStack(spacing: 6) {
          pill("Keep", "tray.and.arrow.down.fill", prominent: true, keep)
          pill("AirDrop", "dot.radiowaves.left.and.right", airdrop)
          if demo != nil {
            pill("Convert", "arrow.triangle.2.circlepath") {}
          } else {
          Menu {
            ForEach(ConvertFormat.allCases, id: \.self) { f in Button("Convert to \(f.title)") { convert(f) } }
          } label: { Label("Convert", systemImage: "arrow.triangle.2.circlepath").font(.system(size: 11.5, weight: .semibold)) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .padding(.horizontal, 9).frame(height: 26).background(Capsule().fill(.white.opacity(0.1)))
            .disabled(!model.files.contains(where: ConvertFormat.canConvert))
          }
        }
        .disabled(model.busy).opacity(model.busy ? 0.5 : 1)
      }
    }
    .padding(12)
    .foregroundStyle(.white)
    .frame(width: PocketController.size.width, height: PocketController.size.height)
    .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.black))
    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 1))
    .environment(\.colorScheme, .dark)
  }

  private func pill(_ t: String, _ s: String, prominent: Bool = false, _ a: @escaping () -> Void) -> some View {
    Button(action: a) {
      Label(t, systemImage: s).font(.system(size: 11.5, weight: .semibold))
        .padding(.horizontal, 10).frame(height: 26)
        .background(Capsule().fill(prominent ? AnyShapeStyle(Brand.accent) : AnyShapeStyle(.white.opacity(0.1))))
        .foregroundStyle(prominent ? Brand.onAccent : .white)
    }
    .buttonStyle(.plain)
  }
}

struct PocketFile: Identifiable { let url: URL; var id: URL { url } }
