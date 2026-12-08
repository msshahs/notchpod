import AppKit
import NotchpodCore
import SwiftUI

// MARK: - Quick notes: storage, Apple Notes, export

/// The notes live in `notes.json` in Notchpod's container: written atomically 0.5 s after the last change (one
/// one-shot task) and on quit. The 1.1 single note (`notes.txt`) becomes note 1 on first launch; the old file is
/// removed only after the new one is written.
@MainActor final class NotesController {
  private let app: AppModel
  private var save: Task<Void, Never>?
  private var undoEnd: Task<Void, Never>?
  private var editedWhileOpen: UUID?   // the note typed into since the island opened ("Ask to send" on close)
  init(app: AppModel) { self.app = app }

  private var dir: URL {
    let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Notchpod", isDirectory: true)
    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
  }
  private var file: URL { dir.appendingPathComponent("notes.json") }

  func load() {
    let fm = FileManager.default
    if let data = try? Data(contentsOf: file) {
      if let s = NotesStore.decode(data) { app.notes = s; return }
      // Unreadable (damaged or from a newer version): set aside, never overwritten.
      try? fm.moveItem(at: file, to: dir.appendingPathComponent("notes-unreadable-\(Int(Date().timeIntervalSince1970)).json"))
      log.error("notes.json unreadable, kept aside")
    }
    let legacy = dir.appendingPathComponent("notes.txt")
    guard let text = try? String(contentsOf: legacy, encoding: .utf8) else { return }
    let date = (try? legacy.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
    app.notes = .migrated(legacy: text, date: date)
    if flush() { try? fm.removeItem(at: legacy); log.info("notes migrated: \(self.app.notes.notes.count, privacy: .public)") }
  }

  /// Every change goes through here (island, Settings), so saving can't be forgotten.
  func edit(_ change: (inout NotesStore) -> Void) {
    let before = app.notes
    change(&app.notes)
    guard app.notes != before else { return }
    if app.notes.notes.map(\.text) != before.notes.map(\.text) || app.notes.currentID != before.currentID { scheduleSave() }
  }

  func typed(_ text: String) {
    edit { $0.setText(text, now: Date()) }
    editedWhileOpen = app.notes.currentID
  }

  /// Deleted notes can come back for `NotesStore.undoSeconds` (one one-shot task ends the offer).
  func delete(_ ids: [UUID]) {
    edit { s in for id in ids { s.delete(id, now: Date()) } }
    if ids.count > 1 { app.notes.expireUndo() }   // Settings deletes a selection after a confirmation: no Undo
    undoEnd?.cancel(); undoEnd = nil
    guard app.notes.deleted != nil else { return }
    undoEnd = Task { [weak self] in
      try? await Task.sleep(for: .seconds(NotesStore.undoSeconds)); guard !Task.isCancelled else { return }
      self?.app.notes.expireUndo()
    }
  }
  func undo() { undoEnd?.cancel(); edit { _ = $0.undoDelete(now: Date()) } }

  private func scheduleSave() {
    save?.cancel()
    save = Task { [weak self] in
      try? await Task.sleep(for: .seconds(0.5)); guard !Task.isCancelled else { return }
      self?.flush()
    }
  }

  @discardableResult func flush() -> Bool {
    save?.cancel(); save = nil
    do {
      try app.notes.encoded().write(to: file, options: [.atomic, .completeFileProtectionUnlessOpen])
      return true
    } catch {
      log.error("notes save failed: \(error.localizedDescription, privacy: .public)")
      return false
    }
  }

  /// The island closed: with "Ask to send to Apple Notes" on, offer the note that was typed into.
  func islandClosed() {
    defer { editedWhileOpen = nil }
    guard Prefs.shared.notesAskAppleNotes, let id = editedWhileOpen,
          let n = app.notes.notes.first(where: { $0.id == id }), !n.isBlank else { return }
    flush()
    Task { @MainActor in   // after the close, outside SwiftUI's update
      let a = NSAlert()
      a.messageText = "Send “\(n.title)” to Apple Notes?"
      a.informativeText = "Notchpod keeps its own copy as well."
      a.addButton(withTitle: "Send"); a.addButton(withTitle: "Not Now")
      a.showsSuppressionButton = true; a.suppressionButton?.title = "Don't ask again"
      NSApp.activate()
      let r = a.runModal()
      if a.suppressionButton?.state == .on { Prefs.shared.notesAskAppleNotes = false }
      if r == .alertFirstButtonReturn { AppleNotes.send([n]) }
    }
  }

  /// "Export All as .txt": one file per note in a new folder inside the folder the user picks (nothing overwritten).
  func exportAll() {
    let open = NSOpenPanel()
    open.canChooseDirectories = true; open.canChooseFiles = false; open.canCreateDirectories = true; open.allowsMultipleSelection = false
    open.prompt = "Export"
    open.message = "Choose where to save your notes. Notchpod makes a new folder there with one .txt file per note."
    NSApp.activate()
    guard open.runModal() == .OK, let base = open.url else { return }
    let stamp = Date().formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) at \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)", timeZone: .current, calendar: .current))
    let folder = base.appendingPathComponent("Notchpod Notes \(stamp)", isDirectory: true)
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
      for (n, name) in zip(app.notes.notes, app.notes.exportNames) {
        try Data(n.text.utf8).write(to: folder.appendingPathComponent(name), options: .atomic)
      }
      NSWorkspace.shared.activateFileViewerSelecting([folder])
    } catch {
      NSAlert(error: error).runModal()
    }
  }
}

/// Apple Notes through its share extension (the system's share sheet: no Apple Events, no permission). If the
/// extension is missing or turned off, the share menu with every service shows instead.
@MainActor enum AppleNotes {
  static let service = NSSharingService.Name("com.apple.Notes.SharingExtension")
  static func send(_ notes: [Note]) {
    let text = notes.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    guard !text.isEmpty else { return }
    NSApp.activate()
    if let s = NSSharingService(named: service), s.canPerform(withItems: [text]) { s.perform(withItems: [text]); return }
    guard let v = NSApp.keyWindow?.contentView ?? NSApp.windows.first(where: \.isVisible)?.contentView, let w = v.window else { return }
    let p = v.convert(w.mouseLocationOutsideOfEventStream, from: nil)
    NSSharingServicePicker(items: [text]).show(relativeTo: CGRect(origin: p, size: CGSize(width: 1, height: 1)), of: v, preferredEdge: .minY)
  }
}

// MARK: - Island card

/// Writing view (the current note fills the card) or the list of notes. Changes animate only when they happen.
struct NotesWidget: View {
  let app: AppModel
  let actions: Actions
  @Environment(\.islandOpen) private var open
  @Environment(\.liveIsland) private var live
  var body: some View {
    // Both views stay built (the island's content is built once): showing the list never builds it mid-animation.
    ZStack {
      NoteWriter(app: app, actions: actions).shown(!app.notesList)
      NotesList(app: app, actions: actions).shown(app.notesList)
    }
    .animation(.smooth(duration: 0.22), value: app.notesList)
    .overlay(alignment: .bottom) {
      if app.notes.deleted != nil {
        UndoBar { actions.noteUndo() }.transition(.move(edge: .bottom).combined(with: .opacity))
      }
    }
    .animation(.spring(duration: 0.3, bounce: 0.15), value: app.notes.deleted?.note.id)
    .onChange(of: open) { _, o in if !o && live { app.notesList = false; actions.notesClosed() } }
  }
}

extension View {
  /// One of the card's two views: the other fades and scales out and takes no clicks or VoiceOver focus.
  fileprivate func shown(_ on: Bool) -> some View {
    opacity(on ? 1 : 0).scaleEffect(on ? 1 : 0.97).allowsHitTesting(on).accessibilityHidden(!on)
  }
}

/// Small plain icon button for the card's header.
private struct NoteButton: View {
  let symbol: String, label: String
  let action: () -> Void
  init(_ symbol: String, _ label: String, action: @escaping () -> Void) { self.symbol = symbol; self.label = label; self.action = action }
  var body: some View { IslandIconButton(symbol: symbol, size: 22, label: label, plain: true, action: action) }
}

struct NoteWriter: View {
  let app: AppModel
  let actions: Actions
  var body: some View {
    let s = app.notes, i = s.index ?? 0
    VStack(alignment: .leading, spacing: 3) {
      HStack(spacing: 0) {
        NoteButton("chevron.left", "Previous note") { turn(-1) { _ = $0.flip(-1) } }.disabled(i == 0)
        NoteButton("chevron.right", "Next note") { turn(1) { _ = $0.flip(1) } }.disabled(i >= s.notes.count - 1)
        Text(s.current?.title ?? "Notes").font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.tail)
          .padding(.leading, 3).contentTransition(.opacity)
        if let p = s.position, s.notes.count > 1 {
          Text(p).font(.system(size: 10).monospacedDigit()).foregroundStyle(Brand.islandSecondary).fixedSize().padding(.leading, 5)
        }
        Spacer(minLength: 2)
        NoteButton("plus", "New note (⌘N)") { turn(-1) { $0.add(now: Date()) } }.keyboardShortcut(app.notesList ? nil : .init("n", modifiers: .command))
        NoteButton("list.bullet", "All notes") { app.notesList = true }
        NoteButton("square.and.arrow.up", "Send to Apple Notes") { if let c = s.current { actions.noteShare([c]) } }
          .disabled(s.current?.isBlank ?? true)
      }
      .foregroundStyle(Brand.islandText)
      .padding(.top, -4)
      ZStack {
        TextEditor(text: Binding(get: { app.notes.current?.text ?? "" }, set: { actions.notesChanged($0) }))
          .font(.system(size: 12))
          .scrollContentBackground(.hidden)
          .scrollIndicators(.never)
          .overlay(alignment: .topLeading) {
            if s.current?.text.isEmpty ?? true {
              Text("Jot something down…").font(.system(size: 12)).foregroundStyle(Brand.islandSecondary).padding(.leading, 5).allowsHitTesting(false)
            }
          }
          .accessibilityLabel(s.current.map { "Note: \($0.title)" } ?? "Quick note")
          // A new editor per page turn (not per keystroke: typing into no note makes one without a turn).
          .id(app.noteTurn)
          .transition(.push(from: app.noteStep > 0 ? .trailing : .leading))
      }
      .clipped()
    }
  }
  /// ‹ › and +: the note slides in from the side it comes from.
  private func turn(_ step: Int, _ change: @escaping (inout NotesStore) -> Void) {
    app.noteStep = step
    withAnimation(.spring(duration: 0.28, bounce: 0.08)) {
      actions.noteEdit(change)
      app.noteTurn += 1
    }
  }
}

struct NotesList: View {
  let app: AppModel
  let actions: Actions
  @FocusState private var focused: Bool
  var body: some View {
    let s = app.notes
    VStack(alignment: .leading, spacing: 3) {
      HStack(spacing: 0) {
        NoteButton("chevron.left", "Back to the note") { app.notesList = false }
        Text("Notes").font(.system(size: 12, weight: .semibold)).padding(.leading, 3)
        if !s.notes.isEmpty { Text("\(s.notes.count)").font(.system(size: 10).monospacedDigit()).foregroundStyle(Brand.islandSecondary).padding(.leading, 5) }
        Spacer(minLength: 2)
        NoteButton("plus", "New note (⌘N)") { newNote() }.keyboardShortcut(app.notesList ? .init("n", modifiers: .command) : nil)
      }
      .padding(.top, -4)
      if s.notes.isEmpty {
        Text("No notes yet. Press + to start one.").font(.system(size: 11)).foregroundStyle(Brand.islandSecondary)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        // The system overlay scroller shows only while scrolling; rows render once per change, nothing ticks.
        ScrollViewReader { proxy in
          ScrollView(.vertical) {
            LazyVStack(spacing: 2) {
              ForEach(s.notes) { n in
                NoteRow(note: n, current: n.id == s.currentID, open: { open(n.id) }, delete: { actions.noteDelete(n.id) }).id(n.id)
              }
            }
          }
          .onChange(of: s.currentID) { _, id in if let id { withAnimation(.smooth(duration: 0.2)) { proxy.scrollTo(id) } } }
        }
      }
    }
    .foregroundStyle(Brand.islandText)
    .animation(.smooth(duration: 0.2), value: s.notes.map(\.id))
    // Keyboard: ↑ ↓ choose, Return opens, ⌘⌫ deletes (with Undo).
    .focusable().focused($focused).focusEffectDisabled()
    .onKeyPress(.upArrow) { actions.noteEdit { _ = $0.flip(-1) }; return .handled }
    .onKeyPress(.downArrow) { actions.noteEdit { _ = $0.flip(1) }; return .handled }
    .onKeyPress(.return) { app.notesList = false; return .handled }
    .onKeyPress(keys: [.delete]) { k in
      guard k.modifiers.contains(.command), let id = s.currentID else { return .ignored }
      actions.noteDelete(id); return .handled
    }
    .onChange(of: app.notesList) { _, l in focused = l }
  }
  private func open(_ id: UUID) { actions.noteEdit { $0.select(id) }; app.noteTurn += 1; app.notesList = false }
  private func newNote() { actions.noteEdit { $0.add(now: Date()) }; app.noteTurn += 1; app.notesList = false }
}

struct NoteRow: View {
  let note: Note
  let current: Bool
  let open: () -> Void
  let delete: () -> Void
  @State private var hover = false
  /// One shared formatter: making one per row cost a dropped frame when the list first appeared.
  private static let ago: RelativeDateTimeFormatter = { let f = RelativeDateTimeFormatter(); f.dateTimeStyle = .named; f.unitsStyle = .abbreviated; return f }()
  var body: some View {
    HStack(spacing: 6) {
      VStack(alignment: .leading, spacing: 1) {
        Text(note.title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1).truncationMode(.tail)
        Text(Self.ago.localizedString(for: note.edited, relativeTo: Date()))
          .font(.system(size: 9.5)).foregroundStyle(Brand.islandSecondary).lineLimit(1)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if hover {
        Button(action: delete) {
          Image(systemName: "trash").font(.system(size: 10.5, weight: .semibold)).frame(width: 22, height: 22)
            .background(Circle().fill(.white.opacity(0.12))).contentShape(Circle())
        }
        .buttonStyle(PressStyle()).help("Delete note").accessibilityLabel("Delete note")
        .transition(.opacity.combined(with: .scale(scale: 0.7)))
      }
    }
    .padding(.horizontal, 7).frame(height: 32)
    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(current ? 0.12 : hover ? 0.07 : 0)))
    .contentShape(Rectangle())
    .onTapGesture(perform: open)
    .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isButton)
    .accessibilityAction(.default, open)
    .accessibilityAction(named: "Delete", delete)
  }
}

private struct UndoBar: View {
  let undo: () -> Void
  var body: some View {
    HStack(spacing: 10) {
      Text("Note deleted").font(.system(size: 10.5, weight: .medium))
      Button("Undo", action: undo).buttonStyle(.plain).font(.system(size: 10.5, weight: .bold)).foregroundStyle(Brand.accent)
    }
    .padding(.horizontal, 12).frame(height: 24)
    .background(Capsule().fill(Color(white: 0.2)).shadow(color: .black.opacity(0.4), radius: 6, y: 2))
    .padding(.bottom, 2)
  }
}

// MARK: - Settings › Notes & Mirror

struct NotesPane: View {
  let app: AppDelegate
  @Bindable var prefs = Prefs.shared
  @State private var selection = Set<UUID>()
  @State private var renaming: UUID?
  @State private var newName = ""
  @State private var confirmDelete = false
  @State private var confirmAll = false
  var body: some View {
    let store = app.model.notes
    let picked = store.notes.filter { selection.contains($0.id) }
    Form {
      Section("Quick notes") {
        Row(title: "Notes widget", info: "Plain-text notes, saved on this Mac as you type (in Notchpod's container). In the island: ‹ › flip through them, + makes one (⌘N), the list shows all of them. While you type, the island stays open; click outside it to close.") {
          Button(prefs.layout.contains(.notes) ? "In your layout" : prefs.layout.canAdd ? "Add to Layout" : "Layout full: remove one first") { prefs.layout.add(.notes) }
            .disabled(prefs.layout.contains(.notes) || !prefs.layout.canAdd)
        }
        Row(title: "Ask to send to Apple Notes when I close a note", info: "When the island closes after you typed in a note, Notchpod offers to send it to Apple Notes through the share sheet. Notchpod keeps its own copy.") {
          Toggle("", isOn: $prefs.notesAskAppleNotes).labelsHidden().toggleStyle(PodSwitch())
        }
      }
      Section {
        if store.notes.isEmpty {
          Text("No notes yet. Type in the island's Notes card to start one.").foregroundStyle(.secondary)
        } else {
          // Plain rows, not a List (an NSTableView here cost ~3 MB more): click selects, ⌘-click adds or removes.
          ScrollView {
            LazyVStack(spacing: 1) {
              ForEach(store.notes) { n in
                let on = selection.contains(n.id)
                HStack {
                  Text(n.title).lineLimit(1)
                  Spacer()
                  Text(n.edited.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(on ? .primary : .secondary).monospacedDigit()
                }
                .padding(.horizontal, 8).frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(on ? Brand.accent.opacity(0.35) : .clear))
                .contentShape(Rectangle())
                .onTapGesture {
                  if NSEvent.modifierFlags.contains(.command) { if on { selection.remove(n.id) } else { selection.insert(n.id) } } else { selection = [n.id] }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { if on { selection.remove(n.id) } else { selection.insert(n.id) } }
              }
            }
          }
          .frame(height: 170)
          if picked.count == 1, let n = picked.first {
            ScrollView {
              Text(n.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }
            .frame(height: 110)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
            .accessibilityLabel("Note text")
          }
          LabeledContent(picked.isEmpty ? "Select notes above" : picked.count == 1 ? "Selected note" : "\(picked.count) notes selected") {
            HStack {
              Button("Rename…") { renaming = picked.first?.id; newName = picked.first?.title ?? "" }.disabled(picked.count != 1)
              Button("Send to Apple Notes") { AppleNotes.send(picked) }.disabled(picked.allSatisfy(\.isBlank))
              Button("Delete…", role: .destructive) { confirmDelete = true }.disabled(picked.isEmpty)
            }
          }
          LabeledContent("All notes") {
            HStack {
              Button("Export All as .txt…") { app.notes.exportAll() }
              Button("Delete All…", role: .destructive) { confirmAll = true }
            }
          }
        }
      } header: { Text(store.notes.isEmpty ? "Your notes" : "Your notes (\(store.notes.count))") }
      Section {
        Row(title: "Camera mirror", info: "Shows your camera in the open island, like a mirror. The camera runs only while the island is open on the Mirror card and you haven't hidden it there; the green camera light shows it. macOS asks for the camera when you turn this on.") {
          Toggle("", isOn: Binding(get: { prefs.mirrorOn }, set: { on in if on { app.actions.enableMirror() } else { prefs.mirrorOn = false } }))
            .labelsHidden().toggleStyle(PodSwitch())
        }
        if app.model.cameraAccess == .denied {
          HStack { Text("Camera access is off for Notchpod.").foregroundStyle(.orange); Spacer(); Button("Open System Settings") { AppDelegate.openPrivacy("Privacy_Camera") } }
        }
        Row(title: "Camera when the island opens", info: "Last used: as you left it with the card's Show / Hide button (shown at first). The camera always stops when the island closes.") {
          Picker("", selection: $prefs.mirrorStart) { ForEach(MirrorStart.allCases, id: \.self) { Text($0.title).tag($0) } }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
        }
        Row(title: "Mirror widget") {
          Button(prefs.layout.contains(.mirror) ? "In your layout" : prefs.layout.canAdd ? "Add to Layout" : "Layout full: remove one first") { prefs.layout.add(.mirror) }
            .disabled(prefs.layout.contains(.mirror) || !prefs.layout.canAdd)
        }
      } header: { Text("Mirror") }
    }
    .confirmationDialog(picked.count == 1 ? "Delete “\(picked.first?.title ?? "")”?" : "Delete \(picked.count) notes?", isPresented: $confirmDelete) {
      Button("Delete", role: .destructive) { app.notes.delete(picked.map(\.id)); selection = [] }
    }
    .confirmationDialog("Delete all \(store.notes.count) notes? This can't be undone.", isPresented: $confirmAll) {
      Button("Delete All", role: .destructive) { app.notes.edit { $0.deleteAll() }; selection = [] }
    }
    .alert("Rename note", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
      TextField("Title", text: $newName)
      Button("Rename") { if let id = renaming { app.notes.edit { $0.rename(id, to: newName, now: Date()) } }; renaming = nil }
      Button("Cancel", role: .cancel) { renaming = nil }
    } message: { Text("The title is the note's first line.") }
  }
}
