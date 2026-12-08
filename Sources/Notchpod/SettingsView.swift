import AppKit
import NotchpodCore
import ServiceManagement
import SwiftUI

/// Which page Settings shows (so "Edit Layout…" or the clipboard menu can open the right one).
@MainActor @Observable final class SettingsState {
  static let shared = SettingsState()
  var page: SettingsPage = .general
  var query = ""
}

enum SettingsPage: String, CaseIterable, Identifiable {
  case general, appearance, layout, displays, gestures
  case popups, music, shelf, clipboard, calendar, agents, downloads, notes, lockscreen
  case exceptions, privacy, about
  case fullscreen   // after the others, so the earlier pages keep their snapshot numbers
  case themes
  var id: String { rawValue }

  var title: String {
    switch self {
    case .general: "General"; case .appearance: "Appearance"; case .layout: "Layout"; case .displays: "Displays"; case .gestures: "Gestures"
    case .popups: "Pop-ups"; case .music: "Music"; case .shelf: "Shelf & Pocket"; case .clipboard: "Clipboard"
    case .calendar: "Calendar & Timer"; case .agents: "AI Agents"; case .downloads: "Downloads"; case .notes: "Notes & Mirror"; case .lockscreen: "Lock Screen"; case .exceptions: "Exceptions"; case .privacy: "Privacy"; case .about: "About"
    case .fullscreen: "Full Screen"; case .themes: "Themes"
    }
  }
  var symbol: String {
    switch self {
    case .general: "gearshape.fill"; case .appearance: "paintbrush.fill"; case .layout: "square.grid.2x2.fill"; case .displays: "display"
    case .gestures: "hand.draw.fill"; case .popups: "capsule.portrait.fill"; case .music: "music.note"; case .shelf: "tray.full.fill"
    case .clipboard: "doc.on.clipboard.fill"; case .calendar: "calendar"; case .agents: "sparkles"; case .downloads: "arrow.down.circle.fill"
    case .notes: "note.text"; case .lockscreen: "lock.fill"; case .exceptions: "eye.slash.fill"
    case .privacy: "hand.raised.fill"; case .about: "info.circle.fill"; case .fullscreen: "arrow.up.left.and.arrow.down.right"
    case .themes: "snowflake"
    }
  }
  var colors: [Color] {
    let c: (UInt32, UInt32) = switch self {
    case .general: (0x9AA0AA, 0x6C727C); case .appearance: (0xFF8AC4, 0xE04F93); case .layout: (0xB7F34A, 0x6FB821); case .displays: (0x5AA8FF, 0x2F6FE0)
    case .gestures: (0xFFB35A, 0xF07B12); case .popups: (0x3A3A3C, 0x0B0B0C); case .music: (0xFF6B7A, 0xE5384C); case .shelf: (0x5AC8FA, 0x1E95D4)
    case .clipboard: (0xB28BFF, 0x7A52E6); case .calendar: (0xFF7A59, 0xE5482A); case .agents: (0xF0A07A, 0xC8643C)
    case .downloads: (0x4FC3F7, 0x1F7FD0); case .notes: (0xFFD36B, 0xE8A317); case .lockscreen: (0x7D8CA8, 0x4A5873); case .exceptions: (0x8E8E93, 0x55555A)
    case .privacy: (0x4CD47E, 0x24A353); case .about: (0x9AA0AA, 0x55595F); case .fullscreen: (0x6E7BFF, 0x3B47D6)
    case .themes: (0x5ED19A, 0x1E8E5A)
    }
    return [Color(hex: c.0), Color(hex: c.1)]
  }
  var blurb: String {
    switch self {
    case .general: "Start with your Mac, choose how the island opens, replay the tour or quit."
    case .appearance: "Black like the camera housing or glass; one accent colour, the size and how it moves."
    case .layout: "Pick up to five widgets for the open island and drag them into order."
    case .displays: "Show, hover-only or off on each screen, where pop-ups appear, and Apple's island."
    case .gestures: "Swipe on the notch to open, close and skip songs, and try your swipes here."
    case .popups: "Small pop-ups beside the notch for volume, charging, accessories, AirPods, Focus and songs."
    case .music: "See what's playing in Music, Spotify or a browser and control it from the island."
    case .shelf: "Keep files on the notch, shake a drag for a Pocket, AirDrop or convert them."
    case .clipboard: "Keep a history of what you copy, choose how it opens and what it never saves."
    case .calendar: "Your next event in the closed notch, the day and month when open, and a timer."
    case .agents: "Follow Claude Code and Codex sessions, approve a command and get a nudge when they finish."
    case .downloads: "Watch downloads from any browser grow beside the closed notch."
    case .notes: "Plain-text notes (send any to Apple Notes) and a camera mirror in the open island."
    case .lockscreen: "Lock and unlock sounds, and a small info row while your Mac is locked."
    case .exceptions: "Hide the island while some apps are in front, and ignore songs from chosen players."
    case .privacy: "What Notchpod may access, and why. Nothing leaves your Mac."
    case .about: "Version, privacy, energy use and the open-source licence."
    case .fullscreen: "While a video or app fills the screen: choose which pop-ups still show."
    case .themes: "Dress the island for the season or every day, or keep it Classic. Nothing changes until you pick one."
    }
  }
  /// Words the sidebar search matches, so "battery", "password" or "swipe" find their page.
  var keywords: String {
    switch self {
    case .general: "login startup open hover click haptic menu bar icon status tour replay reset quit"
    case .appearance: "black glass accent colour color size compact large motion spring simple off reduce idle"
    case .layout: "widgets order reorder music shelf calendar timer clipboard calculator edit workspace"
    case .displays: "screen external monitor all displays hover only off pop-ups island mac dynamic"
    case .gestures: "swipe trackpad skip tester two finger direction reverse natural scrolling"
    case .popups: "wings hud volume battery charging airpods bluetooth focus do not disturb test menu bar safe below mouse keyboard trackpad controller microphone camera in use"
    case .music: "spotify now playing controls artwork skip"
    case .shelf: "files drop airdrop convert pocket shake jpg png heic folders"
    case .clipboard: "history paste password copy search shortcut"
    case .calendar: "events month week timer presets sound alarm live activity"
    case .agents: "ai agent claude code codex hooks approve deny session terminal connect"
    case .downloads: "download progress safari chrome firefox folder"
    case .notes: "notes text jot apple notes export share mirror camera"
    case .lockscreen: "lock unlock sound"
    case .exceptions: "zoom games obs hide apps ignore"
    case .privacy: "permissions bluetooth calendar paste network analytics"
    case .about: "version energy battery cpu licence license source github"
    case .fullscreen: "full screen video movie game quiet hover approvals volume battery timer"
    case .themes: "theme christmas festival holiday season decorations snow lights glow classic live motion calm aurora graphite dot glyph santa sleigh train hat"
    }
  }
  static let groups: [[SettingsPage]] = [[.general, .appearance, .themes, .layout, .displays, .gestures],
                                         [.popups, .fullscreen, .music, .shelf, .clipboard, .calendar, .lockscreen], [.agents, .downloads, .notes], [.exceptions, .privacy], [.about]]
}

struct SettingsView: View {
  let app: AppDelegate
  var state = SettingsState.shared
  static let size = CGSize(width: 880, height: 640)
  static let minSize = CGSize(width: 760, height: 600)

  var body: some View {
    HStack(spacing: 0) {
      Sidebar(state: state).frame(width: 220).probeFrame("settings-sidebar")
      Divider()
      VStack(spacing: 0) {
        PageHeader(page: state.page).padding(.horizontal, 28).padding(.top, 24).padding(.bottom, 2)
        Group {
          switch state.page {
          case .general: GeneralPane(app: app)
          case .appearance: AppearancePane(app: app)
          case .layout: LayoutPane(app: app)
          case .displays: DisplaysPane(app: app)
          case .gestures: GesturesPane(app: app)
          case .popups: PopupsPane(app: app)
          case .music: MusicPane(app: app)
          case .shelf: ShelfPane(app: app)
          case .clipboard: ClipboardPane(app: app)
          case .calendar: CalendarPane(app: app)
          case .agents: AgentsPane(app: app)
          case .downloads: DownloadsPane(app: app)
          case .notes: NotesPane(app: app)
          case .lockscreen: LockPane()
          case .exceptions: ExceptionsPane()
          case .privacy: PrivacyPane(app: app)
          case .about: AboutPane()
          case .fullscreen: FullScreenPane()
          case .themes: ThemesPane()
          }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .probeFrame("settings-page")
      }
      // min 0: nothing in a page can make the column wider than the window (that pushed the whole HStack past both
      // edges, cutting the sidebar on the left and controls on the right). Pages scroll; previews scale.
      .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      .probeFrame("settings-detail")
    }
    .frame(minWidth: Self.minSize.width, maxWidth: .infinity, minHeight: Self.minSize.height, maxHeight: .infinity)
    .background(Color(nsColor: .windowBackgroundColor))
  }
}

private struct Sidebar: View {
  @Bindable var state: SettingsState
  var body: some View {
    let q = state.query.trimmingCharacters(in: .whitespaces).lowercased()
    let match = { (p: SettingsPage) in q.isEmpty || p.title.lowercased().contains(q) || p.keywords.contains(q) }
    VStack(alignment: .leading, spacing: 2) {
      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField("Search", text: $state.query).textFieldStyle(.plain)
          .onSubmit { if let f = SettingsPage.allCases.first(where: match) { state.page = f } }
      }
      .font(.system(size: 12.5))
      .padding(.horizontal, 8).frame(height: 28)
      .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
      .padding(.bottom, 8)
      ScrollView(.vertical) {   // 17 pages: the list scrolls at the window's minimum height
      VStack(alignment: .leading, spacing: 2) {
      ForEach(Array(SettingsPage.groups.enumerated()), id: \.offset) { i, group in
        let shown = group.filter(match)
        if !shown.isEmpty, i > 0 { Divider().padding(.vertical, 5).padding(.horizontal, 6) }
        ForEach(shown) { p in
          Button { state.page = p } label: {
            HStack(spacing: 9) {
              SquircleIcon(symbol: p.symbol, colors: p.colors, size: 22)
              Text(p.title).font(.system(size: 13, weight: state.page == p ? .semibold : .regular))
              Spacer()
            }
            .padding(.horizontal, 8).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8).fill(state.page == p ? Color.primary.opacity(0.09) : .clear))
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(state.page == p ? .isSelected : [])
        }
      }
      if SettingsPage.allCases.filter(match).isEmpty { Text("No matches").font(.callout).foregroundStyle(.secondary).padding(8) }
      }
      }
      .scrollIndicators(.never)
      Spacer(minLength: 6)
      HStack(spacing: 7) {
        PodMark().frame(width: 30)
        Text("Notchpod").font(Brand.Font.wordmark)
      }
      .foregroundStyle(.secondary).padding(.leading, 6)
    }
    .padding(12)
    .background(Color.primary.opacity(0.025))
  }
}

private struct PageHeader: View {
  let page: SettingsPage
  var body: some View {
    HStack(spacing: 14) {
      SquircleIcon(symbol: page.symbol, colors: page.colors, size: 46)
      VStack(alignment: .leading, spacing: 3) {
        Text(page.title).font(.system(size: 20, weight: .bold))
        Text(page.blurb).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      Spacer()
    }
    .accessibilityElement(children: .combine)
  }
}

/// A row: label (+ optional ⓘ) on the left, control on the right.
struct Row<C: View>: View {
  let title: String
  var info: String?
  @ViewBuilder var control: C
  var body: some View {
    LabeledContent {
      control
    } label: {
      HStack(spacing: 5) {
        Text(title)
        if let info { InfoButton(text: info) }
      }
    }
  }
}

/// A picture card for a visual choice (NotchNook pattern): a mini preview, a name and a one-line caption.
struct ChoiceCard<P: View>: View {
  let title: String
  let caption: String
  let selected: Bool
  let action: () -> Void
  @ViewBuilder var preview: P
  var body: some View {
    Button(action: action) {
      VStack(alignment: .leading, spacing: 8) {
        preview.frame(height: 92).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        HStack(spacing: 7) {
          Image(systemName: selected ? "checkmark.circle.fill" : "circle").foregroundStyle(selected ? Brand.accentText : .secondary)
          VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 12.5, weight: .semibold))
            Text(caption).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
          }
        }
      }
      .padding(8)
      .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.04)))
      .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(selected ? Brand.accentText : Color.primary.opacity(0.1), lineWidth: selected ? 2 : 1))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

// MARK: - Previews (live: they read the same Prefs and AppModel as the real island)

/// A mini desktop with the island drawn in a given state, at a scale.
struct IslandPreview<Content: View>: View {
  var state: IslandState
  var layout: IslandLayout
  var scale: CGFloat = 0.5
  var glass = false
  var showWallpaper = true
  var menuBar = false
  var side: CGFloat? = nil   // pop-ups and live activities: their content-sized side
  var bubble: AnyView? = nil // a second live activity in its round bubble right of the pill
  @ViewBuilder var content: Content
  @State private var available: CGFloat?
  var body: some View {
    let s = layout.shape(state, side: side), w = max(s.width, 1), h = s.height
    // Up to `scale`, smaller when the container is narrower (a 4-widget island in a narrow window): never clipped.
    let scale = min(scale, (available.map { $0 * 0.96 } ?? .infinity) / w)
    ZStack(alignment: .top) {
      if showWallpaper { Wallpaper() }
      if menuBar { MenuBarHint() }
      ZStack(alignment: .top) {
        if glass { GlassShell(shape: s, notchHeight: layout.core.height) } else { IslandShape(top: s.topRadius, bottom: s.bottomRadius).fill(.black) }
        content.frame(width: w, height: h, alignment: .top).clipShape(IslandShape(top: s.topRadius, bottom: s.bottomRadius))
          .environment(\.islandGlass, glass)
      }
      .frame(width: w, height: h)
      .overlay(alignment: .topTrailing) {
        if let bubble {
          let d = layout.core.height
          Circle().fill(.black).frame(width: d, height: d).overlay { bubble }
            .offset(x: IslandLayout.bubbleGap + d)
        }
      }
      .shadow(color: .black.opacity(state == .open ? 0.35 : 0), radius: 14, y: 6)
      .scaleEffect(scale, anchor: .top)
      .frame(width: w * scale, height: h * scale, alignment: .top)   // layout takes the scaled size, not the full island
    }
    .frame(minWidth: 0, maxWidth: .infinity)
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { available = $0 }
    .clipped()
  }
}

/// The open island at a third of its size for the Look cards: your widgets' cards with their glyphs, not the live
/// widgets (two full island renders made this page the memory peak of Settings).
struct LookSample: View {
  let layout: IslandLayout
  var body: some View {
    let p = Prefs.shared
    let frames = p.size.cardFrames(for: p.layout, notchHeight: layout.core.height, islandWidth: layout.shape(.open).width)
    ZStack(alignment: .topLeading) {
      ForEach(Array(zip(p.layout.widgets, frames)), id: \.0) { w, f in
        RoundedRectangle(cornerRadius: IslandSize.cardRadius, style: .continuous).fill(.white.opacity(0.09))
          .overlay(Image(systemName: w.symbol).font(.system(size: 40, weight: .semibold)).foregroundStyle(Brand.accent))
          .frame(width: f.width, height: f.height).offset(x: f.minX, y: f.minY)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

/// The Glass shell in previews (the app uses a real behind-window blur): the wallpaper, blurred, under a tint that is
/// black at the notch row and light below, like `IslandRootView.setLook(.glass)`.
struct GlassShell: View {
  let shape: ShapeSize
  let notchHeight: CGFloat
  var body: some View {
    let outline = IslandShape(top: shape.topRadius, bottom: shape.bottomRadius)
    let row = min(1, (notchHeight + 6) / max(shape.height, 1))
    ZStack {
      // No blur: the wallpaper is soft gradients already, and a blurred 1400 × 600 pt layer cost ~10 MB per preview.
      Wallpaper().frame(width: 1400, height: 600).frame(width: max(shape.width, 1), height: shape.height, alignment: .top).clipped()
      Color(white: 0.12).opacity(0.25)
      LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: row * 0.85),
                             .init(color: .black.opacity(0.42), location: min(1, row + 0.12)), .init(color: .black.opacity(0.30), location: 1)],
                     startPoint: .top, endPoint: .bottom)
    }
    .clipShape(outline)
    .overlay(outline.stroke(LinearGradient(colors: [.white.opacity(0), .white.opacity(0.18)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
  }
}

/// A sample 14-inch screen for previews when no real screen is known.
@MainActor func sampleLayout(_ app: AppDelegate? = nil, config: IslandConfig? = nil) -> IslandLayout {
  let s = ScreenInfo(id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 950),
                     safeAreaTop: 32, auxLeftWidth: 663.5, auxRightWidth: 663.5, isBuiltin: true)
  let p = Prefs.shared
  return IslandLayout(screen: s, config: config ?? IslandConfig(openSize: p.size.openSize(for: p.layout, notchHeight: 32), wingStyle: p.wingStyle))
}

// MARK: - Panes

private struct GeneralPane: View {
  let app: AppDelegate
  @Bindable var prefs = Prefs.shared
  @State private var login = SMAppService.mainApp.status == .enabled
  @State private var loginError: String?
  @State private var confirmReset = false
  var body: some View {
    Form {
      Section("Startup") {
        Row(title: "Open Notchpod when you log in", info: "Uses macOS Login Items. Off by default.") {
          Toggle("", isOn: $login).labelsHidden().toggleStyle(PodSwitch())
            .onChange(of: login) { _, v in loginError = app.setLaunchAtLogin(v); login = SMAppService.mainApp.status == .enabled }
        }
        if let loginError { Text(loginError).font(.caption).foregroundStyle(.orange) }
        VStack(alignment: .leading, spacing: 4) {
          Row(title: "Show Notchpod in the menu bar", info: "A small island icon with Settings, Edit Layout, Clipboard History, the tour and Quit.") {
            Toggle("", isOn: $prefs.menuBarIcon).labelsHidden().toggleStyle(PodSwitch())
          }
          Text("Hidden? Open Notchpod again from Applications or Spotlight and Settings appears.").font(.caption).foregroundStyle(.secondary)
        }
      }
      Section("Opening") {
        Row(title: "Open the island", info: "Hover: rest the pointer on the notch for a moment. A quick pass to the menu bar never opens it. Click: only a click opens it.") {
          Picker("", selection: $prefs.openOn) { Text("On hover").tag(OpenTrigger.hover); Text("On click").tag(OpenTrigger.click) }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
        }
        Row(title: "Haptic feedback", info: "A light tap on the trackpad when the island is about to open, and when a Pocket appears.") {
          Toggle("", isOn: $prefs.haptics).labelsHidden().toggleStyle(PodSwitch())
        }
      }
      Section("Help") {
        Row(title: "Getting-started tour", info: "The animated tour from the first launch.") { Button("Show Tour") { app.showTour() } }
      }
      Section("Reset and quit") {
        Row(title: "Reset all settings", info: "Puts every setting back to its default. Your shelf, clipboard history and allowed folders are kept.") {
          Button("Reset…", role: .destructive) { confirmReset = true }
            .confirmationDialog("Reset all Notchpod settings?", isPresented: $confirmReset) { Button("Reset", role: .destructive) { prefs.resetAll() } }
        }
        Row(title: "Quit Notchpod", info: "The island disappears until you open Notchpod again. Opening the app again shows Settings.") {
          Button("Quit") { NSApp.terminate(nil) }
        }
      }
    }
  }
}

private struct AppearancePane: View {
  let app: AppDelegate
  @Bindable var prefs = Prefs.shared
  var body: some View {
    Form {
      Section("Look") {
        HStack(spacing: 12) {
          ChoiceCard(title: "Black", caption: "Solid, like the camera housing", selected: prefs.look == .black, action: { prefs.look = .black }) {
            IslandPreview(state: .open, layout: sampleLayout(), scale: 0.34) { LookSample(layout: sampleLayout()) }
          }
          ChoiceCard(title: "Glass", caption: "Your wallpaper glows through", selected: prefs.look == .glass, action: { prefs.look = .glass }) {
            IslandPreview(state: .open, layout: sampleLayout(), scale: 0.34, glass: true) { LookSample(layout: sampleLayout()) }
          }
        }
        .padding(.vertical, 4)
        Row(title: "Accent colour", info: "One colour for the live parts: level bars, the timer ring, music bars and the main buttons.") {
          HStack(spacing: 8) {
            ForEach(Accent.allCases, id: \.self) { a in
              Button { prefs.accent = a } label: {
                Circle().fill(Color(hex: a.hex)).frame(width: 20, height: 20)
                  .overlay(Circle().strokeBorder(Color.primary.opacity(0.2), lineWidth: 1))
                  .overlay(Circle().strokeBorder(Color.primary, lineWidth: 2).padding(-4).opacity(prefs.accent == a ? 1 : 0))
              }
              .buttonStyle(.plain).help(a.title).accessibilityLabel(a.title).accessibilityAddTraits(prefs.accent == a ? .isSelected : [])
            }
          }
        }
        Row(title: "Open size", info: "How big the open island is. The closed notch always matches your Mac's notch exactly.") {
          Picker("", selection: $prefs.size) { ForEach(IslandSize.allCases, id: \.self) { Text($0.title).tag($0) } }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
        }
      }
      Section("Motion") {
        Row(title: "Animation", info: "Spring: iPhone-style. The island grows with a small bounce, content sharpens in from a blur, the pill pulls in before one activity replaces another, and it closes in two steps. Simple: a plain fade. Off: no animation. Reduce Motion in System Settings always uses Simple.") {
          Picker("", selection: $prefs.motion) {
            Text("Spring").tag(MotionStyle.spring); Text("Simple").tag(MotionStyle.simple); Text("Off").tag(MotionStyle.off)
          }
          .labelsHidden().pickerStyle(.segmented).fixedSize()
        }
        Row(title: "Try it on the real notch") {
          Button("Open and Close") { tryIt() }
        }
      }
      Section("At rest") {
        Row(title: "Closed notch shows", info: "Automatic: a running timer, then music while it plays, then an event starting within the hour. When two things run at once, the second waits in a small round bubble beside the notch. The notch stays exactly notch-sized when nothing is shown.") {
          Picker("", selection: $prefs.idleView) { ForEach(IdleView.allCases, id: \.self) { Text($0.title).tag($0) } }.labelsHidden().fixedSize()
        }
      }
    }
  }
  private func tryIt() {
    Task { @MainActor in
      app.islands.first?.open(); try? await Task.sleep(for: .seconds(1.2)); app.islands.first?.forceClose()
    }
  }
}

/// The layout editor: the real open island in miniature; drag tiles to reorder, × to remove, + to add (max 5).
private struct LayoutPane: View {
  let app: AppDelegate
  @Bindable var prefs = Prefs.shared
  @State private var dragging: WidgetKind?
  var body: some View {
    Form {
      Section {
        IslandPreview(state: .open, layout: sampleLayout(), scale: 0.62) {
          OpenView(model: demoIsland(sampleLayout()), app: app.model, actions: Actions())
        }
        .frame(height: 140)
        .allowsHitTesting(false)
        .accessibilityLabel("Preview of the open island")
      } header: { Text("Preview") } footer: { Text("This is your island with your widgets, live.").font(.caption) }
      Section {
        HStack(spacing: 10) {
          ForEach(prefs.layout.widgets) { w in
            WidgetTile(kind: w, removable: prefs.layout.widgets.count > 1) { prefs.layout.remove(w) }
              .opacity(dragging == w ? 0.4 : 1)
              .onDrag { dragging = w; return NSItemProvider(object: w.rawValue as NSString) }
              .onDrop(of: [.text], delegate: Reorder(target: w, dragging: $dragging, layout: $prefs.layout))
          }
          if prefs.layout.canAdd { Spacer(minLength: 0) }
        }
        .animation(.spring(duration: 0.25, bounce: 0.15), value: prefs.layout)
      } header: { Text("Your widgets · \(prefs.layout.widgets.count) of \(WidgetLayout.limit)") } footer: {
        Text("Drag to reorder. Up to five, so the island stays calm.").font(.caption)
      }
      Section("Add a widget") {
        if prefs.layout.available.isEmpty { Text("All widgets are in use.").foregroundStyle(.secondary) }
        ForEach(prefs.layout.available) { w in
          HStack {
            SquircleIcon(symbol: w.symbol, colors: [Color(hex: 0x3A3A3C), .black], size: 24)
            Text(w.title)
            Spacer()
            Button { prefs.layout.add(w) } label: { Label("Add", systemImage: "plus") }.disabled(!prefs.layout.canAdd)
          }
        }
      }
    }
  }
  private struct Reorder: DropDelegate {
    let target: WidgetKind
    @Binding var dragging: WidgetKind?
    @Binding var layout: WidgetLayout
    func dropEntered(info: DropInfo) {
      guard let d = dragging, d != target, let i = layout.widgets.firstIndex(of: target) else { return }
      layout.move(d, to: i)
    }
    func performDrop(info: DropInfo) -> Bool { dragging = nil; return true }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
  }
}

struct WidgetTile: View {
  let kind: WidgetKind
  var removable = true
  var remove: () -> Void = {}
  var body: some View {
    VStack(spacing: 6) {
      Image(systemName: kind.symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(Brand.accent)
      Text(kind.title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
    }
    .padding(.horizontal, 4)
    .frame(minWidth: 72, maxWidth: 104, minHeight: 70, maxHeight: 70)   // five share the row at the smallest window
    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.black))
    .overlay(alignment: .topTrailing) {
      if removable {
        Button(action: remove) { Image(systemName: "xmark.circle.fill").font(.system(size: 15)).symbolRenderingMode(.palette).foregroundStyle(.white, .gray) }
          .buttonStyle(.plain).padding(4).accessibilityLabel("Remove \(kind.title)")
      }
    }
    .overlay(alignment: .topLeading) {
      Image(systemName: "line.3.horizontal").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.4)).padding(7)
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(kind.title)
  }
}

private struct DisplaysPane: View {
  let app: AppDelegate
  @Bindable var prefs = Prefs.shared
  @State private var screens: [ScreenInfo] = []
  var body: some View {
    Form {
      Section {
        ForEach(screens, id: \.uuid) { s in
          HStack {
            Label {
              VStack(alignment: .leading, spacing: 1) {
                Text(name(s))
                Text(s.isBuiltin ? "Built-in" : "External").font(.caption).foregroundStyle(.secondary)
              }
            } icon: { Image(systemName: s.isBuiltin ? "laptopcomputer" : "display").frame(width: 24) }
            Spacer()
            Picker("", selection: Binding(get: { prefs.displayMode(s, among: screens) }, set: { prefs.displayModes[s.uuid] = $0 })) {
              ForEach(DisplayMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().fixedSize().accessibilityLabel("Island on \(name(s))")
          }
        }
      } header: { Text("Screens") } footer: {
        Text("Only on hover: nothing at rest; rest the pointer at the top centre of that screen to open the island. Pop-ups still appear there briefly. Each screen is remembered, also after you unplug it.").font(.caption)
      }
      Section("Pop-ups") {
        Row(title: "Pop-ups appear on", info: "The display you're using: the screen with the pointer when the pop-up starts. If that screen has no island, the first screen set to Show takes it. Full-screen rules still apply on each screen.") {
          Picker("", selection: $prefs.popupTarget) { ForEach(PopupTarget.allCases, id: \.self) { Text($0.title).tag($0) } }.labelsHidden().fixedSize()
        }
      }
      Section {
        Row(title: "Island Mac mode", info: "On a MacBook Pro with Apple's Dynamic Island, Notchpod sits to its right, never covers it, and turns off the pop-ups Apple already shows (songs, charging, AirPods, Focus). Automatic detects it; untested on that hardware yet.") {
          Picker("", selection: $prefs.islandMac) { ForEach(IslandMacMode.allCases, id: \.self) { Text($0.title).tag($0) } }.labelsHidden().fixedSize()
        }
        LabeledContent("This Mac") {
          Text(prefs.islandMacActive ? "Island Mac mode is on" : "Notch Mac (\(Prefs.model))").foregroundStyle(.secondary)
        }
      } header: { Text("Apple's Dynamic Island") }
    }
    // Live: a screen plugged in or out while this page is open (an event, no polling).
    .onAppear { screens = app.displays().map(\.screen) }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in screens = app.displays().map(\.screen) }
  }
  private func name(_ s: ScreenInfo) -> String {
    NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == s.id }?.localizedName ?? (s.isBuiltin ? "Built-in Display" : "Display")
  }
}

private struct GesturesPane: View {
  let app: AppDelegate
  @Bindable var prefs = Prefs.shared
  var body: some View {
    Form {
      Section("Swipes on the notch") {
        Row(title: "Use swipes", info: "Two fingers on the trackpad with the pointer on the notch. A mouse wheel works too: one notch down opens.") {
          Toggle("", isOn: $prefs.gestures).labelsHidden().toggleStyle(PodSwitch())
        }
        legend("arrow.down", "Swipe down", "Open")
        legend("arrow.up", "Swipe up", "Close")
        legend("arrow.right", "Swipe right", prefs.swipeSongs == .natural ? "Next song" : "Previous song")
        legend("arrow.left", "Swipe left", prefs.swipeSongs == .natural ? "Previous song" : "Next song")
        Row(title: "Song swipes", info: "Natural: fingers right plays the next song. Reversed: fingers left plays the next song. Swipes follow your fingers, so this means the same whether natural scrolling (System Settings › Trackpad) is on or off.") {
          Picker("", selection: $prefs.swipeSongs) { ForEach(SwipeSongs.allCases, id: \.self) { Text($0.title).tag($0) } }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
        }
      }
      Section {
        GestureTester().frame(height: 150)
      } header: { Text("Try it") } footer: { Text("Swipe with two fingers inside the box. It uses the same recogniser as the notch.").font(.caption) }
    }
  }
  private func legend(_ s: String, _ a: String, _ b: String) -> some View {
    LabeledContent { Text(b).foregroundStyle(.secondary) } label: { Label(a, systemImage: s) }
  }
}

/// A pad that recognises two-finger swipes with the notch's own SwipeRecognizer.
struct GestureTester: NSViewRepresentable {
  func makeNSView(context: Context) -> TesterView { TesterView() }
  func updateNSView(_ v: TesterView, context: Context) {}

  final class TesterView: NSView {
    private var recognizer = SwipeRecognizer()
    private let label = NSTextField(labelWithString: "Swipe here")
    private let arrow = NSImageView()
    override init(frame: NSRect) {
      super.init(frame: frame)
      wantsLayer = true
      layer?.cornerRadius = 14
      layer?.backgroundColor = NSColor.black.cgColor
      label.textColor = .white; label.font = .systemFont(ofSize: 15, weight: .semibold); label.alignment = .center
      arrow.symbolConfiguration = .init(pointSize: 30, weight: .semibold)
      arrow.contentTintColor = NSColor(hex: Prefs.shared.accent.hex)
      let stack = NSStackView(views: [arrow, label]); stack.orientation = .vertical
      stack.translatesAutoresizingMaskIntoConstraints = false
      addSubview(stack)
      NSLayoutConstraint.activate([stack.centerXAnchor.constraint(equalTo: centerXAnchor), stack.centerYAnchor.constraint(equalTo: centerYAnchor)])
      setAccessibilityLabel("Gesture tester. Swipe with two fingers.")
    }
    required init?(coder: NSCoder) { fatalError() }
    override func scrollWheel(with e: NSEvent) {
      let phase: SwipeRecognizer.Phase = e.momentumPhase != [] ? .momentum
        : e.phase.contains(.began) ? .began : e.phase.contains(.ended) || e.phase.contains(.cancelled) ? .ended
        : e.phase.contains(.changed) ? .changed : .none
      guard let s = recognizer.feed(deltaX: e.scrollingDeltaX, deltaY: e.scrollingDeltaY, phase: phase,
                                    inverted: e.isDirectionInvertedFromDevice, precise: e.hasPreciseScrollingDeltas) else { return }
      let (sym, text) = switch s {
      case .down: ("arrow.down.circle.fill", "Down: opens")
      case .up: ("arrow.up.circle.fill", "Up: closes")
      case .left: ("arrow.left.circle.fill", "Fingers left: \(Prefs.shared.swipeSongs.next(.left)! ? "next" : "previous") song")
      case .right: ("arrow.right.circle.fill", "Fingers right: \(Prefs.shared.swipeSongs.next(.right)! ? "next" : "previous") song")
      }
      arrow.image = NSImage(systemSymbolName: sym, accessibilityDescription: text)
      label.stringValue = text
      NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [.announcement: text])
    }
  }
}

private struct PopupsPane: View {
  let app: AppDelegate
  @Bindable var prefs = Prefs.shared
  var body: some View {
    Form {
      Section("Style") {
        HStack(spacing: 12) {
          ChoiceCard(title: "Wings", caption: "Beside the notch, like Alcove", selected: prefs.wingStyle == .beside, action: { prefs.wingStyle = .beside }) {
            WingPreview(style: .beside)
          }
          ChoiceCard(title: "Below", caption: "Never covers menu-bar items", selected: prefs.wingStyle == .below, action: { prefs.wingStyle = .below }) {
            WingPreview(style: .below)
          }
        }
        .padding(.vertical, 4)
      }
      Section {
        ForEach(WingKind.allCases) { k in
          if k == .focus && !prefs.focusSeen {
            HStack {
              Label(k.title, systemImage: k.symbol)
              InfoButton(text: "macOS has no public Focus signal. Notchpod listens for the notification other notch apps use; this option appears once your Mac has sent it. Turn Do Not Disturb on and off once to check.")
              Spacer()
              Text("Waiting for macOS").foregroundStyle(.secondary)
            }
          } else {
            HStack {
              Label(k.title, systemImage: k.symbol)
              InfoButton(text: info(k))
              Spacer()
              Button("Test") { test(k) }.controlSize(.small)
              Toggle("", isOn: Binding(get: { prefs.wingOn(k) }, set: { prefs.wings[k] = $0 })).labelsHidden().toggleStyle(PodSwitch())
            }
          }
        }
      } header: { Text("Show a pop-up for") } footer: {
        Text("Brightness isn't offered: macOS has no public way to see brightness changes without Accessibility. The macOS volume display still appears; Notchpod adds its own beside the notch.").font(.caption)
      }
      Section("Beside the notch") {
        Row(title: "Microphone or camera in use", info: "A small orange microphone (or green camera) and the app's name beside the notch while another app uses them, after a short pop-up when it starts. Notchpod only reads whether they are in use: it never listens or records, and macOS asks for nothing. Cameras don't say which app uses them. The green and orange dots macOS shows in the menu bar stay as they are.") {
          Toggle("", isOn: $prefs.captureOn).labelsHidden().toggleStyle(PodSwitch())
        }
        Row(title: "Using an iPhone hotspot", info: "A small green link beside the notch while your Mac's internet comes through a Personal Hotspot or another connection macOS marks as metered, so you can go easy on big downloads. Notchpod only reads the connection type; it never uses the network.") {
          Toggle("", isOn: $prefs.hotspotOn).labelsHidden().toggleStyle(PodSwitch())
        }
      }
    }
  }
  private func info(_ k: WingKind) -> String {
    switch k {
    case .volume: "When the volume or mute changes on the current output."
    case .battery: "Plugging in, unplugging, fully charged, low (20 %) and very low (10 %) battery."
    case .unlock: "The lock opens beside the notch when you unlock your Mac, like Face ID on iPhone."
    case .accessories: "Magic Mouse, Keyboard and Trackpad (and other mice and keyboards that report a battery) and game controllers: a ring with the battery level when one connects, and a warning at 10 %. No permission needed. AirPods and headphones don't share their battery with apps."
    case .bluetooth: "Any Bluetooth device connecting or disconnecting: AirPods, headphones, keyboards, mice, game controllers. macOS asks for Bluetooth access when you turn this on. Battery levels of headphones aren't available to apps."
    case .focus: "Focus or Do Not Disturb turning on or off."
    case .nowPlaying: "A new song, when the closed notch isn't already showing music."
    }
  }
  private func test(_ k: WingKind) {
    let w: Wing = switch k {
    case .volume: Wing(symbol: "speaker.wave.2.fill", label: "Volume", value: "56 %", seconds: 2, level: 0.56)
    case .battery: Wing(symbol: "battery.100percent.bolt", label: "Charging", value: "80 %", tint: .green, seconds: 2.5, level: 0.8)
    case .accessories: AccessoryBattery.wing(name: "Magic Mouse", kind: .magicMouse, percent: 82, connected: true)
    case .unlock: unlockWing
    case .bluetooth: bluetoothWing(name: "AirPods Pro", kind: .headphones, connected: true)
    case .focus: focusWing(on: true)
    case .nowPlaying: Wing(symbol: "play.fill", label: "Midnight Drive", value: "Neon Alley")
    }
    app.islands.forEach { $0.forceClose() }
    app.show(w)
  }
}

struct WingPreview: View {
  let style: WingStyle
  var wing = Wing(symbol: "speaker.wave.2.fill", label: "Volume", value: "56 %", level: 0.56)
  var scale: CGFloat = 0.62
  var body: some View {
    let l = sampleLayout(config: IslandConfig(wingStyle: style))
    IslandPreview(state: .wing, layout: l, scale: scale, menuBar: true, side: WingView.side(for: wing)) {
      WingView(wing: wing, coreWidth: l.core.width, height: l.core.height, style: style)
    }
  }
}

/// A suggestion of menu-bar items either side of the notch (previews only).
struct MenuBarHint: View {
  var body: some View {
    HStack {
      HStack(spacing: 8) { Image(systemName: "apple.logo"); Text("Finder").bold(); Text("File"); Text("Edit") }
      Spacer()
      HStack(spacing: 8) { Image(systemName: "wifi"); Image(systemName: "battery.75percent"); Text("9:41") }
    }
    .font(.system(size: 7)).foregroundStyle(.white.opacity(0.85)).padding(.horizontal, 8).frame(height: 20)
  }
}

private struct MusicPane: View {
  let app: AppDelegate
  @Bindable var prefs = Prefs.shared
  var body: some View {
    let model = app.model
    Form {
      Section {
        Row(title: "Song recognition (ShazamKit)", info: "Adds a \"What's playing?\" button to the music card. When you press it, Notchpod listens with the microphone for up to 12 seconds (macOS asks for the microphone the first time). ShazamKit turns the sound into a signature on your Mac and sends only that signature to Apple to find the song; the sound itself isn't shared and a signature can't be turned back into sound. Nothing listens until you press the button. With headphones on, the microphone can't hear your Mac.") {
          Toggle("", isOn: $prefs.songRecognition).labelsHidden().toggleStyle(PodSwitch())
        }
      } header: { Text("What's playing?") }
      Section("Players") {
        LabeledContent { Text("Song, artist, artwork · play, pause, skip").foregroundStyle(.secondary) } label: { Label("Music", systemImage: "music.note") }
        LabeledContent { Text(spotifyControls ? "Song, artist · play, pause, skip" : "Song and artist").foregroundStyle(.secondary) } label: {
          HStack(spacing: 5) {
            Label("Spotify", systemImage: "dot.radiowaves.left.and.right")
            InfoButton(text: "Spotify's artwork needs the internet, which Notchpod never uses. Controlling Spotify needs a permission the App Store build doesn't have; the website build has it.")
          }
        }
#if WEBSITE
          LabeledContent { Text("Song, artist, artwork · play, pause, skip").foregroundStyle(.secondary) } label: {
            HStack(spacing: 5) {
              Label("Browsers, YouTube Music, podcasts", systemImage: "safari")
              InfoButton(text: "This build reads what macOS shows in Control Centre › Now Playing, for any app: Safari, Chrome, YouTube Music, podcasts. It uses the open-source mediaremote-adapter, which runs inside Notchpod's sandbox and never uses the internet. Not in the App Store version (Apple doesn't allow it there).")
            }
          }
#else
          Row(title: "Browser music (YouTube, YouTube Music)", info: "Reads the title of a YouTube or YouTube Music tab in Safari or Chrome, so the song shows in the island. macOS asks once per browser. Limits: only the tab's title is read (no page script), so Notchpod can't tell playing from paused, shows no artwork and has no play/pause for browser tabs: \"Show in Chrome\" brings the tab to the front instead. Energy: Notchpod only looks while Safari or Chrome is open with a YouTube tab, every 4 seconds, and stops when the tab or the browser closes. Other browsers, podcasts and apps: only in the website version.") {
            Toggle("", isOn: $prefs.browserMusic).labelsHidden().toggleStyle(PodSwitch())
              .onChange(of: prefs.browserMusic) { _, on in if on { app.music.browser.askPermission() } }
          }
          if prefs.browserMusic, let note = model.browserNote { Text(note).font(.caption).foregroundStyle(.orange) }
#endif
      }
      Section("Control") {
        Row(title: "Permission to control Music", info: "macOS asks the first time you press play, pause or skip in the island. Notchpod never starts Music by itself.") {
          Text(status(model.musicControl)).foregroundStyle(.secondary)
        }
        Row(title: "Pop-up when the song changes") {
          Toggle("", isOn: Binding(get: { prefs.wingOn(.nowPlaying) }, set: { prefs.wings[.nowPlaying] = $0 })).labelsHidden().toggleStyle(PodSwitch())
        }
        Row(title: "Live bars in the closed notch", info: "Shown while a song plays, if Appearance › Closed notch shows is Automatic or Music. The bars follow play/pause only; Notchpod never listens to the audio.") {
          Text(prefs.idleView == .auto || prefs.idleView == .music ? "On" : "Off").foregroundStyle(.secondary)
        }
      }
    }
  }
  private var spotifyControls: Bool { MusicController.spotifyEntitled }
  private func status(_ c: AppModel.MusicControl) -> String {
    switch c { case .allowed: "Allowed"; case .denied: "Not allowed (System Settings › Privacy › Automation)"; case .unavailable: "Unavailable"; case .unknown: "Asked on first use" }
  }
}

private struct ShelfPane: View {
  let app: AppDelegate
  @Bindable var prefs = Prefs.shared
  var body: some View {
    Form {
      Section("Shelf") {
        LabeledContent("Files on the shelf") {
          HStack { Text("\(app.model.shelf.count)").foregroundStyle(.secondary); Button("Clear") { app.actions.shelfClear() }.disabled(app.model.shelf.isEmpty) }
        }
        LabeledContent { Text("Keep on the Shelf · AirDrop").foregroundStyle(.secondary) } label: {
          HStack(spacing: 5) { Text("Drop targets"); InfoButton(text: "Drag files onto the notch: it opens with two targets. The left keeps the files on the shelf (they stay there after a restart); the right sends them with AirDrop.") }
        }
      }
      Section("Pocket") {
        Row(title: "Shake to open a Pocket", info: "While dragging files anywhere, shake the pointer left and right. A small Pocket opens under it: drop the files in, then keep, AirDrop or convert them. Uses a click watcher that needs no permission.") {
          Toggle("", isOn: $prefs.shakeToPocket).labelsHidden().toggleStyle(PodSwitch())
        }
        Row(title: "Shake sensitivity") {
          Picker("", selection: $prefs.shakeSensitivity) { ForEach(ShakeDetector.Sensitivity.allCases, id: \.self) { Text($0.title).tag($0) } }
            .labelsHidden().pickerStyle(.segmented).fixedSize().disabled(!prefs.shakeToPocket)
        }
      }
      Section {
        LabeledContent { Text("JPG · PNG · HEIC · TIFF").foregroundStyle(.secondary) } label: {
          HStack(spacing: 5) { Text("Convert images to"); InfoButton(text: "Converted copies are saved next to the original with the same name (photo.heic → photo.jpg). The original is never changed. The first time in a folder, macOS asks you to allow it.") }
        }
      } header: { Text("Convert") }
    }
  }
}

private struct ClipboardPane: View {
  let app: AppDelegate
  @Bindable var prefs = Prefs.shared
  @State private var confirmClear = false
  var body: some View {
    Form {
      Section("Clipboard") {
        Row(title: "Keep a clipboard history", info: "Stored only on this Mac, in Notchpod's own container. Passwords and anything marked secret or temporary by the app you copy from are never saved.") {
          Toggle("", isOn: $prefs.clipboardOn).labelsHidden().toggleStyle(PodSwitch())
        }
        Row(title: "Open with ⌃⌥V", info: "Shows the history as a shelf along the bottom of the screen. Click a card to copy it, then paste with ⌘V.") {
          Toggle("", isOn: $prefs.clipboardHotkey).labelsHidden().toggleStyle(PodSwitch())
        }.disabled(!prefs.clipboardOn)
        Row(title: "In the island", info: "Add the Clipboard widget in Layout to see the latest items in the open island.") {
          Button(prefs.layout.contains(.clipboard) ? "In your layout" : "Add to Layout") { prefs.layout.add(.clipboard) }
            .disabled(prefs.layout.contains(.clipboard) || !prefs.layout.canAdd)
        }
        Row(title: "Show it now") { Button("Open History") { app.actions.showClipboard() } }.disabled(!prefs.clipboardOn)
      }
      Section {
        Row(title: "Paste access", info: "macOS 15.4 and later can ask before an app reads what you copied. Choose Allow for Notchpod in System Settings › Privacy & Security › Paste from Other Apps so it doesn't ask each time.") {
          HStack {
            Text(access(app.model.clipboardAccess)).foregroundStyle(.secondary)
            Button("Open System Settings") { AppDelegate.openPrivacy("Privacy_Pasteboard") }.controlSize(.small)
          }
        }
      } header: { Text("macOS privacy") }
      Section("History") {
        Row(title: "Keep up to") {
          Picker("", selection: $prefs.clipboardLimit) { ForEach([50, 100, 200, 500, 1000], id: \.self) { Text("\($0) items").tag($0) } }.labelsHidden().fixedSize()
        }
        Row(title: "Keep items for") {
          Picker("", selection: $prefs.clipboardRetention) { ForEach(ClipRetention.allCases, id: \.self) { Text($0.title).tag($0) } }.labelsHidden().fixedSize()
        }
        Row(title: "Clear history when Notchpod quits") { Toggle("", isOn: $prefs.clipboardClearOnQuit).labelsHidden().toggleStyle(PodSwitch()) }
        Row(title: "Delete all history") {
          Button("Clear Everything…", role: .destructive) { confirmClear = true }
            .confirmationDialog("Delete the whole clipboard history, pinned items too?", isPresented: $confirmClear) {
              Button("Delete", role: .destructive) { app.clipboard.clear(keepPinned: false) }
            }
        }
      }
      Section {
        ForEach(prefs.clipboardIgnored, id: \.self) { id in
          HStack {
            Text(appName(id)); Text(id).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button { prefs.clipboardIgnored.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain).accessibilityLabel("Stop ignoring \(appName(id))")
          }
        }
        RunningAppMenu(title: "Add App…") { id in if !prefs.clipboardIgnored.contains(id) { prefs.clipboardIgnored.append(id) } }
      } header: { Text("Never save copies from") }
    }
  }
  private func access(_ a: AppModel.Access) -> String {
    switch a { case .allowed: "Always allowed"; case .denied: "Denied: history can't grow"; case .ask: "Asks each time"; case .notAsked: "Not asked yet" }
  }
}

func appName(_ id: String) -> String {
  NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? id
}

/// "Add App…": a menu of the apps running now (no file access, no permission).
struct RunningAppMenu: View {
  let title: String
  let pick: (String) -> Void
  var body: some View {
    Menu(title) {
      ForEach(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }
        .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }, id: \.processIdentifier) { a in
        Button(a.localizedName ?? a.bundleIdentifier!) { pick(a.bundleIdentifier!) }
      }
    }
    .fixedSize()
  }
}

private struct CalendarPane: View {
  let app: AppDelegate
  @Bindable var prefs = Prefs.shared
  var body: some View {
    Form {
      Section("Calendar") {
        Row(title: "Show my calendar", info: "Reads events from the calendars on this Mac (iCloud, Google, Exchange… as set up in Internet Accounts). macOS asks for Calendar access when you turn this on. Notchpod never changes your events.") {
          Toggle("", isOn: $prefs.calendarOn).labelsHidden().toggleStyle(PodSwitch())
        }
        if app.model.calendarAccess == .denied {
          HStack { Text("Calendar access is off for Notchpod.").foregroundStyle(.orange); Spacer(); Button("Open System Settings") { AppDelegate.openPrivacy("Privacy_Calendars") } }
        }
        Row(title: "Week numbers") { Toggle("", isOn: $prefs.weekNumbers).labelsHidden().toggleStyle(PodSwitch()) }
        LabeledContent { Text("Starting within the hour").foregroundStyle(.secondary) } label: {
          HStack(spacing: 5) { Text("Next event in the closed notch"); InfoButton(text: "Shown when Appearance › Closed notch shows is Automatic or Next event. It updates exactly when an event starts or ends, not on a timer.") }
        }
      }
      Section {
        ForEach(prefs.timerPresets.indices, id: \.self) { i in
          HStack {
            Text("Preset \(i + 1)")
            Spacer()
            TextField("", value: preset(i), format: .number).labelsHidden().frame(width: 52).multilineTextAlignment(.trailing)
              .accessibilityLabel("Preset \(i + 1) minutes")
            Stepper("", value: preset(i), in: TimerPresets.range).labelsHidden()
            Text("min").foregroundStyle(.secondary)
            Button { prefs.timerPresets.remove(at: i) } label: { Image(systemName: "minus.circle") }
              .buttonStyle(.borderless).disabled(prefs.timerPresets.count == 1).accessibilityLabel("Remove preset \(i + 1)")
          }
        }
        HStack {
          Button("Add Preset") { prefs.timerPresets.append(min((prefs.timerPresets.max() ?? 0) + 5, TimerPresets.range.upperBound)) }
            .disabled(prefs.timerPresets.count >= TimerPresets.limit)
          Spacer()
          Button("Restore Defaults") { prefs.timerPresets = TimerPresets.defaults }.disabled(prefs.timerPresets == TimerPresets.defaults)
        }
        Row(title: "Play a sound when it ends", info: "One of the Mac's alert sounds, at the system volume. The pop-up shows either way.") {
          Toggle("", isOn: $prefs.timerSound).labelsHidden().toggleStyle(PodSwitch())
        }
        Row(title: "Sound") {
          HStack(spacing: 6) {
            Picker("", selection: $prefs.timerSoundName) { ForEach(TimerSound.names, id: \.self) { Text($0).tag($0) } }.labelsHidden().fixedSize()
            Button { TimerSound.play(prefs.timerSoundName) } label: { Image(systemName: "play.circle") }.buttonStyle(.borderless).accessibilityLabel("Play the sound")
          }
        }
        .disabled(!prefs.timerSound)
        .onChange(of: prefs.timerSoundName) { _, n in TimerSound.play(n) }   // picking one plays it
        LabeledContent { Text("Ring and time beside the notch").foregroundStyle(.secondary) } label: { Text("While it runs") }
        LabeledContent { Text("macOS 27.3 and later (planned)").foregroundStyle(.secondary) } label: {
          HStack(spacing: 5) { Text("Live Activity"); InfoButton(text: "On macOS 27.3 the timer will also show in Apple's menu-bar Live Activities and Dynamic Island. The macOS SDK on this build machine doesn't offer ActivityKit for Mac yet, so it isn't in this version.") }
        }
      } header: { Text("Timer") } footer: {
        Text("Up to four start buttons on the timer card, shortest first. +1 minute while it runs.").font(.caption)
      }
    }
  }
  /// One preset, clamped to 1 minute … 24 hours; safe while a row is being removed.
  private func preset(_ i: Int) -> Binding<Int> {
    Binding(get: { prefs.timerPresets.indices.contains(i) ? prefs.timerPresets[i] : 1 },
            set: { v in if prefs.timerPresets.indices.contains(i) { prefs.timerPresets[i] = min(max(v, TimerPresets.range.lowerBound), TimerPresets.range.upperBound) } })
  }
}

private struct FullScreenPane: View {
  @Bindable var prefs = Prefs.shared
  var body: some View {
    Form {
      Section {
        Row(title: "Quiet when something fills the screen", info: "A full-screen app or a full-screen video (also a browser video in full screen): no live activity beside the notch, and only the pop-ups you choose below. Apps you hide in Exceptions stay hidden. Off: Notchpod stays out of full-screen Spaces.") {
          Toggle("", isOn: $prefs.quietFullScreen).labelsHidden().toggleStyle(PodSwitch())
        }
        Row(title: "Hover opens the island in full screen", info: "Rest the pointer on the notch to open the island while something fills the screen. Off: only a click opens it.") {
          Toggle("", isOn: $prefs.fullScreenHover).labelsHidden().toggleStyle(PodSwitch())
        }.disabled(!prefs.quietFullScreen)
      }
      Section {
        ForEach(PopupKind.listed) { k in
          HStack {
            Label(k.title, systemImage: k.symbol)
            Spacer()
            Toggle("", isOn: Binding(get: { prefs.showsInFullScreen(k) }, set: { prefs.fullScreenPopups[k] = $0 }))
              .labelsHidden().toggleStyle(PodSwitch()).accessibilityLabel("Show \(k.title) in full screen")
          }
        }
      } header: { Text("Show in full screen") } footer: {
        Text("A pop-up that is off here simply waits: nothing is queued for later. Pop-ups switched off in Pop-ups or AI Agents never show.").font(.caption)
      }
      .disabled(!prefs.quietFullScreen)
    }
  }
}

private struct LockPane: View {
  @Bindable var prefs = Prefs.shared
  var body: some View {
    Form {
      Section("Sounds") {
        Row(title: "Sound on lock and unlock", info: "A soft system sound at your normal volume. Off by default.") {
          Toggle("", isOn: $prefs.lockSounds).labelsHidden().toggleStyle(PodSwitch())
        }
      }
      Section {
        Row(title: "Info row while locked (experimental)", info: "Battery and the current song under the notch on the lock screen. App Store apps may only use public macOS features, and macOS may keep this row behind the lock screen. If you don't see it, it isn't possible on your Mac yet.") {
          Toggle("", isOn: $prefs.lockRow).labelsHidden().toggleStyle(PodSwitch())
        }
      } header: { Text("Lock screen") }
    }
  }
}

private struct ExceptionsPane: View {
  @Bindable var prefs = Prefs.shared
  var body: some View {
    Form {
      Section {
        if prefs.hideWhileFrontmost.isEmpty { Text("None. Add Zoom, a game or OBS, for example.").foregroundStyle(.secondary) }
        ForEach(prefs.hideWhileFrontmost, id: \.self) { id in
          HStack {
            Text(appName(id)); Spacer()
            Button { prefs.hideWhileFrontmost.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain).accessibilityLabel("Remove \(appName(id))")
          }
        }
        RunningAppMenu(title: "Add App…") { id in if !prefs.hideWhileFrontmost.contains(id) { prefs.hideWhileFrontmost.append(id) } }
      } header: { Text("Hide the island while these apps are in front") }
      Section("Ignore songs from") {
        ForEach(["Music", "Spotify"], id: \.self) { p in
          Toggle(p, isOn: Binding(get: { prefs.muteNowPlaying.contains(p) }, set: { on in
            prefs.muteNowPlaying.removeAll { $0 == p }; if on { prefs.muteNowPlaying.append(p) }
          })).toggleStyle(PodSwitch())
        }
      }
    }
  }
}

private struct PrivacyPane: View {
  let app: AppDelegate
  @Bindable var prefs = Prefs.shared
  var body: some View {
    let m = app.model
    let rows: [(String, String, String, Bool, AppModel.Access)] = [
      ("dot.radiowaves.left.and.right", "Bluetooth", "Pop-ups when AirPods or other devices connect", prefs.wingOn(.bluetooth), m.bluetoothAccess),
      ("calendar", "Calendars", "Your next event and the day view", prefs.calendarOn, m.calendarAccess),
      ("music.note", "Automation: Music", "Play, pause, skip and artwork", m.musicControl != .unknown, m.musicControl == .allowed ? .allowed : m.musicControl == .denied ? .denied : .notAsked),
      ("doc.on.clipboard", "Paste from other apps", "Clipboard history", prefs.clipboardOn, m.clipboardAccess),
      ("camera", "Camera", "Mirror, only while the island shows it", prefs.mirrorOn, m.cameraAccess),
      ("mic", "Microphone", "Song recognition, only after you press What's playing?", prefs.songRecognition, SongRecognizer.access),
      ("arrow.down.circle", "Downloads folder", "Names and sizes of downloads in progress", prefs.downloadsOn, m.downloadsFolder != nil ? .allowed : .notAsked),
    ]
    Form {
      Section {
        HStack(spacing: 12) {
          Image(systemName: "lock.shield.fill").font(.system(size: 26)).foregroundStyle(.green)
          VStack(alignment: .leading, spacing: 2) {
            Text("Nothing leaves your Mac.").font(.system(size: 14, weight: .semibold))
            Text("Notchpod has no network access at all: macOS's App Sandbox blocks it. No accounts, no analytics, no servers. The one exception is yours to use: song recognition asks Apple's ShazamKit to match a short sound signature (never the sound itself).").font(.system(size: 12)).foregroundStyle(.secondary)
          }
        }
        .padding(.vertical, 4)
      }
      Section {
        ForEach(rows, id: \.1) { r in
          HStack(spacing: 10) {
            Image(systemName: r.0).frame(width: 22).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) { Text(r.1); Text(r.2).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            Text(!r.3 ? "Feature off" : r.4 == .allowed ? "✓ Allowed" : r.4 == .denied ? "Denied" : "Asked when used")
              .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(r.4 == .allowed && r.3 ? .green : .secondary)
          }
        }
      } header: { Text("Asked only when you switch the feature on") }
      Section("Never asked for") {
        Text("Accessibility, Input Monitoring, Screen Recording, Microphone, Location, Full Disk Access, Contacts.").foregroundStyle(.secondary)
      }
      Section {
        HStack { Text("Folders allowed for Convert"); Spacer(); Button("Remove All") { app.removeGrants() } }
      } footer: { Text("Converted copies are saved next to originals only inside folders you allowed.").font(.caption) }
    }
  }
}

private struct AboutPane: View {
  var body: some View {
    let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    Form {
      Section {
        HStack(spacing: 16) {
          PodMark().frame(width: 84)
          VStack(alignment: .leading, spacing: 3) {
            Text("Notchpod").font(.system(size: 20, weight: .bold))
            Text("Version \(v) (\(b)) · free and open source (MIT)").foregroundStyle(.secondary)
          }
        }
        .padding(.vertical, 6)
      }
      Section("Privacy") {
        Text("No network access (blocked by the App Sandbox), no analytics, no accounts. Clipboard history and the shelf list stay in Notchpod's container on this Mac. Song recognition (off by default) uses Apple's ShazamKit.")
        Link("Privacy Policy", destination: Brand.privacyURL)
      }
      Section("Energy, measured on a MacBook Pro (M5 Max)") {
        LabeledContent("Idle, island closed") { Text("0.0 % CPU · 0 wake-ups a second").foregroundStyle(.secondary) }
        LabeledContent("Opening and closing") { Text("120 frames a second, then idle within 1 s").foregroundStyle(.secondary) }
        LabeledContent("Clipboard history on") { Text("No polling: checks only after a click or an app switch").foregroundStyle(.secondary) }
      }
      Section("Licences") {
        Text("Notchpod uses Apple frameworks only. The notch outline is adapted from DynamicNotchKit by Kai Azim (MIT); full notices ship in the app.").foregroundStyle(.secondary)
        if let u = Bundle.main.url(forResource: "THIRD_PARTY", withExtension: "md") { Button("Show Licences") { NSWorkspace.shared.open(u) } }
        if let src = Brand.sourceURL { Link("Source code", destination: src) } else { Text("Source code: coming with the public beta").foregroundStyle(.secondary) }
      }
    }
  }
}

/// An island model for previews (a fixed state, no controller).
@MainActor func demoIsland(_ l: IslandLayout, state: IslandState = .open, compact: AppModel.Compact? = nil, app: AppModel = DemoData.model) -> IslandModel {
  let m = IslandModel(layout: l); m.displayed = compact == nil ? state : .compact; m.settled = m.displayed
  if let compact { m.compact = compact; m.lastCompact = compact; m.compactSide = CompactContent.side(for: compact, app: app) }
  return m
}
