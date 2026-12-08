import AppKit
import Foundation
import Testing
@testable import NotchpodCore

@Suite struct CalculatorTests {
  func run(_ keys: String) -> Calculator {
    var c = Calculator()
    for ch in keys { if let k = Calculator.key(for: ch) { c.press(k) } }
    return c
  }
  @Test func precedenceAndDecimals() {
    #expect(run("2+3*4=").result == "14")                 // × before +
    #expect(run("0.1+0.2=").result == "0.3")              // Decimal, not binary floating point
    #expect(run("10/4=").result == "2.5")
    #expect(run("1/3=").result == "0.3333333333")         // 10 decimals at most
    #expect(run("7-10=").result == "-3")
    #expect(run("1/0=").result == Calculator.error)
    #expect(run("1/0=").copyText == nil)
  }
  @Test func editing() {
    #expect(run("12+-3").expression == "12−3")           // a second operator replaces the first
    #expect(run("007").expression == "7")                 // no leading zeros
    #expect(run("1..5").expression == "1.5")              // one point per number
    #expect(run(".5").expression == "0.5")
    var c = run("123"); c.press(.delete); #expect(c.expression == "12")
    c.press(.clear); #expect(c.display == "0" && c.result == nil)
    c = run("50"); c.press(.percent); #expect(c.expression == "0.5")
    c = run("5*3"); c.press(.sign); #expect(c.expression == "5×-3"); c.press(.equals); #expect(c.result == "-15")
    c.press(.sign); #expect(c.expression == "15")         // sign after "=" continues from the answer
  }
  @Test func continuesOrRestartsAfterEquals() {
    var c = run("2+2=")
    c.press(.op(.mul)); c.press(.digit(3)); c.press(.equals)
    #expect(c.result == "12")                             // an operator continues from the answer
    c.press(.digit(9)); #expect(c.expression == "9" && c.result == nil)   // a digit starts over
    #expect(run("2+2").copyText == "4")                   // copy before "=": the value so far
    #expect(Calculator.evaluate("2+") == nil && Calculator.evaluate("") == nil && Calculator.evaluate("a") == nil)
  }
  @Test func keyboardMap() {
    #expect(Calculator.key(for: "x") == .op(.mul) && Calculator.key(for: "/") == .op(.div) && Calculator.key(for: "\r") == .equals)
    #expect(Calculator.key(for: ",") == .point && Calculator.key(for: "q") == nil && Calculator.key(for: "٣") == nil)
  }
  /// The island panel's key handler: what each key press does, and which ones go on to the system.
  @Test func typedKeys() {
    var c = Calculator()
    for (chars, want) in [("9", Calculator.Typed.key(.digit(9))), ("+", .key(.op(.add))), ("\r", .key(.equals)), ("\u{03}", .key(.equals)),
                          ("\u{7F}", .key(.delete)), ("\u{F728}", .key(.delete)), ("x", .key(.op(.mul))), ("c", .key(.clear))] {
      #expect(c.typed(chars, command: false) == want, "\(chars)")
    }
    #expect(c.typed("c", command: true) == .copy && c.typed("v", command: true) == nil && c.typed("1", command: true) == nil)
    #expect(c.typed("q", command: false) == nil && c.typed("12", command: false) == nil && c.typed("", command: false) == nil)
    #expect(c.typed("\u{1B}", command: false) == nil)                   // Esc on an empty line goes on (closes the island)
    for ch in "9+1\r" { if case .key(let k)? = c.typed(String(ch), command: false) { c.press(k) } }
    #expect(c.display == "10")
    #expect(c.typed("\u{1B}", command: false) == .key(.clear))          // Esc clears first
  }
  /// Real key events from key codes (US layout), as the keyboard sends them: digits, ⇧8 = ×, Return, ⌘9 not ours.
  @Test func keyEventsFromKeyCodes() {
    var c = Calculator()
    func send(_ code: CGKeyCode, _ flags: CGEventFlags = []) {
      let g = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!
      g.flags = flags   // explicit: with no source the event would take the live keyboard's modifiers
      let e = NSEvent(cgEvent: g)!
      if case .key(let k)? = c.typed(e.characters ?? "", command: e.modifierFlags.contains(.command)) { c.press(k) }
    }
    for code: CGKeyCode in [25, 18] { send(code) }        // 9 1
    send(28, .maskShift)                                  // * (⇧8)
    send(23); send(36)                                    // 5 Return
    #expect(c.display == "455")
    send(25, .maskCommand)                                // ⌘9: goes on, nothing typed
    send(22)                                              // 6 starts over
    #expect(c.display == "6")
  }
  @Test func formatsHugeNumbers() {
    #expect(run("999999999*999999999=").result == "1e+18")
    #expect(Calculator.format(Decimal(string: "-0")!) == "0")
  }
}

@Suite struct TimerPresetTests {
  @Test func normalizes() {
    #expect(TimerPresets.normalized([]) == TimerPresets.defaults)
    #expect(TimerPresets.normalized([25, 5, 5, 0, 9999]) == [1, 5, 25, 1440])   // clamped, deduped, sorted
    #expect(TimerPresets.normalized([1, 2, 3, 4, 5, 6]).count == TimerPresets.limit)
  }
  @Test func labels() {
    #expect(TimerPresets.label(5) == "5m" && TimerPresets.label(60) == "1h" && TimerPresets.label(90) == "1h30" && TimerPresets.label(125) == "2h05")
  }
}

@Suite struct SwipeSongsTests {
  @Test func directions() {
    #expect(SwipeSongs.natural.next(.right) == true && SwipeSongs.natural.next(.left) == false)
    #expect(SwipeSongs.reversed.next(.right) == false && SwipeSongs.reversed.next(.left) == true)
    #expect(SwipeSongs.natural.next(.down) == nil && SwipeSongs.reversed.next(.up) == nil)
  }
  /// Fingers right is "right" with natural scrolling on or off, so the choice means the same either way.
  @Test func independentOfNaturalScrolling() {
    for inverted in [false, true] {
      var r = SwipeRecognizer()
      _ = r.feed(deltaX: 0, deltaY: 0, phase: .began, inverted: inverted, precise: true)
      let s = r.feed(deltaX: inverted ? -30 : 30, deltaY: 0, phase: .changed, inverted: inverted, precise: true)
      #expect(s == .right)
      #expect(SwipeSongs.reversed.next(s!) == false)
    }
  }
}
