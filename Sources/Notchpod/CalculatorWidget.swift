import AppKit
import NotchpodCore
import SwiftUI

/// A small calculator card: the line on top (copy button beside it), a 5 × 4 keypad below. Keys or the keyboard (the
/// island panel's `onKey`, while open under the pointer or after a click): digits, + - * / x, Return or =, Delete, Esc or c
/// clears, ⌘C copies (`Calculator.typed`). No clock, no network.
struct CalculatorWidget: View {
  let app: AppModel
  let actions: Actions

  private static let rows: [[(String, Calculator.Key, String)]] = [
    [("7", .digit(7), "7"), ("8", .digit(8), "8"), ("9", .digit(9), "9"), ("÷", .op(.div), "Divide"), ("C", .clear, "Clear")],
    [("4", .digit(4), "4"), ("5", .digit(5), "5"), ("6", .digit(6), "6"), ("×", .op(.mul), "Multiply"), ("⌫", .delete, "Delete")],
    [("1", .digit(1), "1"), ("2", .digit(2), "2"), ("3", .digit(3), "3"), ("−", .op(.sub), "Minus"), ("%", .percent, "Percent")],
    [("0", .digit(0), "0"), (".", .point, "Point"), ("±", .sign, "Change sign"), ("+", .op(.add), "Plus"), ("=", .equals, "Equals")],
  ]

  var body: some View {
    let c = app.calc
    VStack(spacing: 4) {
      HStack(alignment: .bottom, spacing: 4) {
        VStack(alignment: .trailing, spacing: 0) {
          Text(c.result == nil ? " " : c.expression).font(.system(size: 9.5, weight: .medium).monospacedDigit())
            .foregroundStyle(Brand.islandSecondary).lineLimit(1).truncationMode(.head)
          Text(c.display).font(.system(size: 18, weight: .semibold).monospacedDigit())
            .lineLimit(1).minimumScaleFactor(0.45).truncationMode(.head)
            .contentTransition(.numericText()).animation(.snappy(duration: 0.15), value: c.display)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityElement(children: .ignore).accessibilityLabel("Result \(c.display)")
        IslandIconButton(symbol: "doc.on.doc", size: 22, label: "Copy result", plain: true) { copy() }
          .disabled(c.copyText == nil)
      }
      .frame(height: 30)
      Grid(horizontalSpacing: 3, verticalSpacing: 3) {
        ForEach(Self.rows.indices, id: \.self) { r in
          GridRow {
            ForEach(Self.rows[r], id: \.0) { title, key, label in keyButton(title, key, label) }
          }
        }
      }
    }
    .onHover { if $0 { takeKeys() } }
  }

  private func keyButton(_ title: String, _ key: Calculator.Key, _ label: String) -> some View {
    let isOp: Bool = { if case .op = key { true } else { false } }()
    return Button { press(key) } label: {
      Text(title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
          .fill(key == .equals ? AnyShapeStyle(Brand.accent) : AnyShapeStyle(.white.opacity(isOp ? 0.16 : 0.08))))
        .foregroundStyle(key == .equals ? Brand.onAccent : isOp ? Brand.accent : .white)
        .contentShape(Rectangle())
    }
    .buttonStyle(PressStyle())
    .accessibilityLabel(label)
  }

  private func press(_ key: Calculator.Key) { app.calc.press(key); takeKeys() }

  /// Pointer on the card or a click on it: the keyboard leaves a note being typed and comes here (the panel's `onKey`).
  private func takeKeys() {
    guard let w = NSApp.keyWindow as? NotchPanel, w.firstResponder is NSTextView else { return }
    w.makeFirstResponder(nil)
  }

  private func copy() { if let t = app.calc.copyText { actions.copyText(t) } }
}

/// The timer's end sound: one of the system alert sounds (Settings › Calendar & Timer), at the system volume.
enum TimerSound {
  static let names: [String] = {
    let files = (try? FileManager.default.contentsOfDirectory(atPath: "/System/Library/Sounds")) ?? []
    let n = files.map { ($0 as NSString).deletingPathExtension }.sorted()
    return n.isEmpty ? ["Glass"] : n
  }()
  static func play(_ name: String) {
    let s = NSSound(named: name) ?? NSSound(named: "Glass")
    s?.stop(); s?.play()
  }
}
