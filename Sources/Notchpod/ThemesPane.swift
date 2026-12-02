import NotchpodCore
import SwiftUI

/// Settings › Themes: Everyday looks and festivals (Christmas now). Opt-in: Classic is the default and draws nothing extra.
struct ThemesPane: View {
  @Bindable var prefs = Prefs.shared
  /// Thumbnails are painted on first sight and dropped with the page (sprites at a small scale, then let go).
  @State private var thumbs = ThumbStore()
  private let columns = [GridItem(.adaptive(minimum: 168, maximum: 230), spacing: 12)]
  private let month = Calendar.current.component(.month, from: Date())

  var body: some View {
    Form {
      Section("Everyday") {
        LazyVGrid(columns: columns, spacing: 12) {
          ForEach(EverydayTheme.allCases) { e in
            ThemeCard(title: e.title, caption: e.available ? e.caption : "Coming soon", number: nil, selected: prefs.theme == .everyday(e),
                      enabled: e.available, thumb: thumbs.image(.everyday(e))) { prefs.theme = .everyday(e) }
          }
        }
        .padding(.vertical, 4)
      }
      ForEach(Festival.allCases) { f in
        Section {
          LazyVGrid(columns: columns, spacing: 12) {
            ForEach(f.choices) { c in
              if case .christmas(let look) = c {
                ThemeCard(title: look.title, caption: look.caption, number: look.number, selected: prefs.theme == c, enabled: true,
                          thumb: thumbs.image(c)) { prefs.theme = c }
              }
            }
          }
          .padding(.vertical, 4)
        } header: {
          HStack(spacing: 8) {
            Text(f.title)
            if f.inSeason(month: month) {
              Text("In season").font(.system(size: 10.5, weight: .semibold)).padding(.horizontal, 6).padding(.vertical, 2)
                .background(Capsule().fill(Color.green.opacity(0.18))).foregroundStyle(.green)
            }
          }
        } footer: {
          Text("Decorations never take clicks. Hover them to play: sweep the snow off the edge, swing the ornaments, run the train, wave at Santa. Only the island itself opens the island. The hat and a sleigh parked in an empty stretch of the menu bar are the only pieces over the menu bar.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
      }
      Section {
        Row(title: "Live motion", info: "Live: festive looks keep gently moving: lights twinkle, a few flakes drift, an ornament sways now and then. Calm: still at rest, moving only when you hover or open the island, when a timer ends or a device connects, and now and then for the sleigh and the train. Off: moves only when you touch it. Every option pauses while the display sleeps, the screen is locked, something is full screen, or Low Power Mode or Reduce Motion is on.") {
          Picker("", selection: $prefs.themeMotion) { ForEach(ThemeMotion.allCases) { Text($0.title).tag($0) } }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
        }
      } footer: {
        Text("Live costs a little: the app itself stays at 0 % CPU (the system animates), and the window server works a bit more while lights twinkle. Calm costs nothing at rest.")
          .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
    }
  }
}

/// Paints a thumbnail when its card first appears. Nothing is cached here: a card keeps its own picture and lets it go
/// when the grid recycles it, so the page never holds all twenty-odd pictures at once.
@MainActor @Observable final class ThumbStore {
  @ObservationIgnored private lazy var art = Art(scale: 0.85)   // thumbnails paint at 1.25 px/pt: small sprites are plenty
  static let size = CGSize(width: 220, height: 72)

  func image(_ theme: ThemeChoice) -> () -> CGImage {
    { [self] in Decor.thumbnail(theme, art: art, size: Self.size, scale: 1.25) }
  }
}

private struct ThemeCard: View {
  let title: String
  let caption: String
  let number: String?
  let selected: Bool
  let enabled: Bool
  let thumb: () -> CGImage
  let action: () -> Void
  @State private var image: CGImage?

  var body: some View {
    Button(action: action) {
      VStack(alignment: .leading, spacing: 7) {
        ZStack(alignment: .topLeading) {
          Group {
            if let image { Image(decorative: image, scale: 1.25).resizable().aspectRatio(contentMode: .fill) }
            else { Color.black.opacity(0.85) }
          }
          .frame(height: 62).frame(maxWidth: .infinity).clipped()
          .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
          if let number {
            Text(number).font(.system(size: 11, weight: .bold)).foregroundStyle(Color(red: 0.11, green: 0.05, blue: 0.02))
              .padding(.horizontal, 6).padding(.vertical, 1.5).background(Capsule().fill(Brand.accent)).padding(5)
          }
        }
        HStack(spacing: 6) {
          Image(systemName: selected ? "checkmark.circle.fill" : "circle").foregroundStyle(selected ? Brand.accentText : .secondary)
          VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Text(caption).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
          }
        }
      }
      .padding(7)
      .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.primary.opacity(0.04)))
      .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(selected ? Brand.accentText : Color.primary.opacity(0.1), lineWidth: selected ? 2 : 1))
      .opacity(enabled ? 1 : 0.5)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(!enabled)
    .accessibilityLabel(number.map { "\($0), \(title)" } ?? title)
    .accessibilityHint(caption)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .task { await Task.yield(); if image == nil { image = thumb() } }   // one card per turn: the page stays responsive
  }
}
