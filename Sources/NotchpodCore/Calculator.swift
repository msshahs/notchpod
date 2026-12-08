import Foundation

/// The calculator widget: an expression typed key by key, evaluated with × ÷ before + − on "=". Decimal arithmetic,
/// so 0.1 + 0.2 is 0.3. Pure state: no clock, nothing runs between key presses.
public struct Calculator: Equatable, Sendable {
  public enum Op: String, CaseIterable, Sendable { case add = "+", sub = "−", mul = "×", div = "÷" }
  public enum Key: Equatable, Sendable { case digit(Int), point, op(Op), equals, clear, delete, percent, sign }

  /// What was typed, e.g. "12×3+4". A negative number carries an ASCII "-" ("5×-2"); operators use − × ÷.
  public private(set) var expression = ""
  /// The answer after "=" ("Error" for 1÷0); typing a digit starts over, an operator continues from it.
  public private(set) var result: String?

  public init() {}

  /// The big line: the answer, or what is being typed.
  public var display: String { result ?? (expression.isEmpty ? "0" : expression) }
  /// What Copy puts on the clipboard: the answer, or the value of what is typed so far.
  public var copyText: String? {
    if let result { return result == Self.error ? nil : result }
    return Self.evaluate(expression).map(Self.format)
  }

  public static let error = "Error"
  static let maxLength = 40

  public mutating func press(_ key: Key) {
    switch key {
    case .clear: expression = ""; result = nil
    case .delete:
      if result != nil { result = nil } else if !expression.isEmpty { expression.removeLast() }
    case .digit(let d):
      if result != nil { expression = ""; result = nil }
      guard (0...9).contains(d), expression.count < Self.maxLength else { return }
      if lastNumber == "0" { expression.removeLast() }        // no leading zeros
      else if lastNumber == "-0" { expression.removeLast() }
      expression += String(d)
    case .point:
      if result != nil { expression = ""; result = nil }
      guard !lastNumber.contains("."), expression.count < Self.maxLength else { return }
      expression += lastNumber.isEmpty || lastNumber == "-" ? "0." : "."
    case .op(let op):
      continueFromResult()
      guard expression.count < Self.maxLength else { return }
      if expression.isEmpty { expression = "0" }
      if let last = expression.last, Op(rawValue: String(last)) != nil || last == "-" || last == "." {
        expression.removeLast()                                // a second operator replaces the first
        if let l = expression.last, Op(rawValue: String(l)) != nil { expression.removeLast() }
      }
      expression += op.rawValue
    case .equals:
      guard result == nil, !expression.isEmpty else { return }
      result = Self.evaluate(expression).map(Self.format) ?? Self.error
    case .percent:
      continueFromResult()
      replaceLastNumber { $0 / 100 }
    case .sign:
      continueFromResult()
      let n = lastNumber
      guard !n.isEmpty else { expression += "-"; return }
      expression.removeLast(n.count)
      expression += n.hasPrefix("-") ? String(n.dropFirst()) : "-" + n
    }
  }

  public enum Typed: Equatable, Sendable { case key(Key), copy }

  /// A key press (its characters, ⌘ held or not) → what it does here; nil = not the calculator's, it goes on.
  /// Esc clears, and once the line is 0 it goes on (the island closes). ⌘C copies; other ⌘ keys go on.
  public func typed(_ characters: String, command: Bool) -> Typed? {
    if command { return characters.lowercased() == "c" ? .copy : nil }
    guard characters.count == 1, let ch = characters.first else { return nil }
    switch ch {
    case "\u{1B}": return display == "0" ? nil : .key(.clear)
    case "\u{F728}", "\u{03}": return .key(ch == "\u{03}" ? .equals : .delete)   // forward delete; keypad Enter
    default: return Self.key(for: ch).map(Typed.key)
    }
  }

  /// Keyboard input: digits, . , + - * / x, = and Return, Delete, Escape or c, %.
  public static func key(for character: Character) -> Key? {
    if let d = character.wholeNumberValue, character.isASCII { return .digit(d) }
    switch character {
    case ".", ",": return .point
    case "+": return .op(.add)
    case "-", "−": return .op(.sub)
    case "*", "x", "X", "×": return .op(.mul)
    case "/", "÷": return .op(.div)
    case "=", "\r", "\n": return .equals
    case "%": return .percent
    case "c", "C": return .clear
    case "\u{7F}", "\u{08}": return .delete
    default: return nil
    }
  }

  private mutating func continueFromResult() {
    guard let r = result else { return }
    expression = r == Self.error ? "" : r
    result = nil
  }

  /// The number being typed at the end of the expression ("-3.5"), or "" right after an operator.
  private var lastNumber: String {
    String(expression.reversed().prefix { $0.isNumber || $0 == "." || $0 == "-" }.reversed())
  }

  private mutating func replaceLastNumber(_ f: (Decimal) -> Decimal) {
    let n = lastNumber
    guard let v = Decimal(string: n, locale: Self.posix) else { return }
    expression.removeLast(n.count)
    expression += Self.format(f(v))
  }

  static let posix = Locale(identifier: "en_US_POSIX")

  /// × and ÷ first, then + and −, left to right. nil for anything malformed or a division by zero.
  public static func evaluate(_ expression: String) -> Decimal? {
    var numbers: [Decimal] = [], ops: [Op] = [], current = ""
    for ch in expression {
      if let op = Op(rawValue: String(ch)) {
        guard let v = Decimal(string: current, locale: posix) else { return nil }
        numbers.append(v); ops.append(op); current = ""
      } else if ch.isNumber || ch == "." || ch == "-" {
        current.append(ch)
      } else { return nil }
    }
    guard let last = Decimal(string: current, locale: posix), current != "-" else { return nil }
    numbers.append(last)
    // Pass 1: fold × and ÷ into the number before them.
    var terms = [numbers[0]], adds: [Op] = []
    for (i, op) in ops.enumerated() {
      let n = numbers[i + 1]
      switch op {
      case .mul: terms[terms.count - 1] *= n
      case .div: guard n != 0 else { return nil }; terms[terms.count - 1] /= n
      case .add, .sub: terms.append(n); adds.append(op)
      }
    }
    // Pass 2: + and −.
    var total = terms[0]
    for (i, op) in adds.enumerated() { total = op == .add ? total + terms[i + 1] : total - terms[i + 1] }
    return total
  }

  /// Plain digits, at most 10 decimals, no trailing zeros; very large or small values in scientific notation.
  public static func format(_ value: Decimal) -> String {
    var v = value, r = Decimal()
    NSDecimalRound(&r, &v, 10, .plain)
    let s = NSDecimalNumber(decimal: r).description(withLocale: posix)
    if s.count <= 16 { return s == "-0" ? "0" : s }
    return String(format: "%.8g", NSDecimalNumber(decimal: r).doubleValue)
  }
}
