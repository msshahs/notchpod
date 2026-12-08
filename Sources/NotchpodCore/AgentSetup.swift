import Foundation

// MARK: One-click Connect
//
// Adds and removes Notchpod's entries in the agent's own config file, and nothing else: Claude Code's
// `~/.claude/settings.json` (hooks) and Codex's `~/.codex/config.toml` (top-level `notify`). Text in, text out; the app
// does the file access (a folder the user allowed), the backup and the atomic write. Our entries are recognised by the
// helper path inside the app bundle, so moving the app or another tool's hooks never confuse them.

public enum AgentSetup {
  /// Every entry we write runs this helper; nothing else in a config file is ever changed.
  public static let marker = "/Contents/Helpers/notchpod-agent"

  public enum Failure: Error, Equatable {
    /// The file isn't valid JSON / TOML we can edit safely: nothing is written.
    case invalid
    /// Codex already runs another program for `notify` (it allows one); the user chooses to keep both or not.
    case notifyTaken([String])
  }

  public static func isOurs(_ path: String) -> Bool { path.hasSuffix(marker) }

  /// Shell-quoted, as the hook command runs through a shell.
  static func quoted(_ path: String) -> String { "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'" }

  /// The one command form we write: guarded, so a deleted or moved app makes the hook a silent no-op (exit 0) instead of
  /// failing every tool call in the agent.
  public static func command(helper: String, _ args: String) -> String {
    let q = quoted(helper)
    return "if [ -x \(q) ]; then \(q) \(args); fi"
  }

  /// `sh -n`: the command parses. One we can't check counts as bad, so nothing is written.
  static func parses(_ c: String) -> Bool {
    let p = Process()   // energy-ok: one short `sh -n` per distinct hook command, only when a config file is about to be written
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = ["-n", "-c", c]
    p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return false }
    p.waitUntilExit()
    return p.terminationReason == .exit && p.terminationStatus == 0
  }

  /// Last check before any settings.json text leaves here: strict JSON and every command of ours parses as shell.
  static func checked(_ text: String) throws(Failure) -> String {
    guard JSONValue.parse(text) != nil, Set(claudeCommands(text)).allSatisfy(parses) else { throw .invalid }
    return text
  }

  // MARK: Claude Code

  /// SubagentStart / SubagentStop (added in 1.1): sub-agents, so a turn that ends while helpers work isn't "done".
  public static let claudeEvents = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest",
                                    "Notification", "SubagentStart", "SubagentStop", "Stop", "StopFailure", "SessionEnd"]
  /// A PermissionRequest waits up to 120 s for Approve / Deny; every other hook returns at once.
  static func timeout(_ event: String) -> Int { event == "PermissionRequest" ? 130 : 5 }
  static func claudeGroup(_ event: String, helper: String) -> JSONValue { claudeGroup(event, command: command(helper: helper, "claude")) }
  static func claudeGroup(_ event: String, command: String) -> JSONValue {
    .object([("hooks", .array([.object([("type", .string("command")), ("command", .string(command)),
                                        ("timeout", .raw(String(timeout(event))))])]))])
  }

  /// The hooks block for the Advanced (paste it yourself) path.
  public static func claudeSnippet(helper: String) -> String {
    JSONValue.object([("hooks", .object(claudeEvents.map { ($0, .array([claudeGroup($0, helper: helper)])) }))]).text()
  }

  /// settings.json with our hooks (replacing any older ones of ours); `nil` = the file doesn't exist yet.
  public static func claudeConnect(_ text: String?, helper: String) throws(Failure) -> String {
    var (root, hooks) = try claudeRoot(text)
    hooks = strip(hooks).hooks
    for e in claudeEvents {
      var groups = hooks.first { $0.0 == e }?.1.array ?? []
      groups.append(claudeGroup(e, helper: helper))
      hooks.set(e, .array(groups))
    }
    root.set("hooks", .object(hooks))
    return try checked(JSONValue.object(root).text(newline: text.map { $0.hasSuffix("\n") || $0.allSatisfy(\.isWhitespace) } ?? true))
  }

  /// settings.json without our hooks; everything else as it was. Returns the text unchanged if there were none.
  public static func claudeDisconnect(_ text: String) throws(Failure) -> (text: String, removed: Int) {
    var (root, hooks) = try claudeRoot(text)
    let s = strip(hooks)
    guard s.removed > 0 else { return (text, 0) }
    hooks = s.hooks
    if hooks.isEmpty { root.removeAll { $0.0 == "hooks" } } else { root.set("hooks", .object(hooks)) }
    return (JSONValue.object(root).text(newline: text.hasSuffix("\n")), s.removed)
  }

  /// Rewrites each hook of ours to the canonical guarded command for `helper` (the app moved, an older or damaged form)
  /// and adds the events a newer Notchpod needs (`--private` kept). Never adds anything when none of ours is there.
  /// `nil` when there is nothing to update or the result fails the check.
  public static func claudeRefresh(_ text: String, helper: String) -> String? {
    guard let r = try? claudeRoot(text) else { return nil }
    var (root, hooks) = r, changed = false
    hooks = hooks.map { e in
      guard case .array(let groups) = e.1 else { return e }
      return (e.0, .array(groups.map { g in
        g.mapHandlers { h in
          guard let c = h.string("command"), let new = refreshed(command: c, helper: helper), new != c else { return h }
          changed = true
          return h.setting("command", .string(new))
        }
      }))
    }
    let ours = { (e: String) in (hooks.first { $0.0 == e }?.1.array ?? []).flatMap { $0.object?.first { $0.0 == "hooks" }?.1.array ?? [] }
      .compactMap { $0.string("command") }.filter { $0.contains(marker) } }
    if let template = claudeEvents.lazy.flatMap(ours).first {
      for e in claudeEvents where ours(e).isEmpty {
        hooks.set(e, .array((hooks.first { $0.0 == e }?.1.array ?? []) + [claudeGroup(e, command: template)]))
        changed = true
      }
    }
    guard changed else { return nil }
    root.set("hooks", .object(hooks))
    return try? checked(JSONValue.object(root).text(newline: text.hasSuffix("\n")))
  }

  /// Our hook commands found in settings.json (none = not connected).
  public static func claudeCommands(_ text: String) -> [String] {
    guard let hooks = (try? claudeRoot(text))?.1 else { return [] }
    return hooks.flatMap { $0.1.array ?? [] }.flatMap { $0.object?.first { $0.0 == "hooks" }?.1.array ?? [] }
      .compactMap { $0.string("command") }.filter { $0.contains(marker) }
  }

  /// Any command of ours (plain, guarded, moved or damaged) → the whole canonical command for `helper`; nil if not ours.
  /// Never splices the old text: 1.1.0 did, and turned the guarded form into broken shell.
  static func refreshed(command c: String, helper: String) -> String? {
    guard c.contains(marker) else { return nil }
    return command(helper: helper, c.contains("--private") ? "claude --private" : "claude")
  }

  private static func claudeRoot(_ text: String?) throws(Failure) -> (JSONObject, JSONObject) {
    guard let text, !text.allSatisfy(\.isWhitespace) else { return ([], []) }
    guard case .object(let root)? = JSONValue.parse(text) else { throw .invalid }
    guard let h = root.first(where: { $0.0 == "hooks" })?.1 else { return (root, []) }
    guard case .object(let hooks) = h else { throw .invalid }
    // Every event must be a list of groups: anything else is a file we don't understand, so we don't touch it.
    for (_, v) in hooks { guard case .array = v else { throw .invalid } }
    return (root, hooks)
  }

  /// Removes our handlers; a group left with no handlers and an event left with no groups go too.
  private static func strip(_ hooks: JSONObject) -> (hooks: JSONObject, removed: Int) {
    var removed = 0
    let out: JSONObject = hooks.compactMap { e in
      guard case .array(let groups) = e.1 else { return e }
      let kept = groups.compactMap { g -> JSONValue? in
        guard case .object(let o) = g, case .array(let hs)? = o.first(where: { $0.0 == "hooks" })?.1 else { return g }
        let left = hs.filter { !($0.string("command")?.contains(marker) ?? false) }
        guard left.count != hs.count else { return g }
        removed += hs.count - left.count
        return left.isEmpty ? nil : g.setting("hooks", .array(left))
      }
      return kept.isEmpty && !groups.isEmpty ? nil : (e.0, .array(kept))
    }
    return (out, removed)
  }

  // MARK: Codex

  /// Runs Notchpod's helper, then the user's own notify program with the same arguments ($0 = our helper).
  public static let chainScript = #"for j; do :; done; "$0" codex "$j"; exec "$@""#

  public static func codexNotify(helper: String) -> [String] { [helper, "codex"] }
  public static func codexNotifyLine(helper: String) -> String { "notify = " + TOMLNotify.array(codexNotify(helper: helper)) }
  /// The `command = …` line of a Codex hook in the paste-it-yourself snippet: the same guarded form.
  public static func codexHookCommand(helper: String) -> String { "command = " + TOMLNotify.basic(command(helper: helper, "codex")) }

  /// config.toml with `notify` pointing at our helper. An existing notify of another program throws `.notifyTaken`,
  /// unless `chain` keeps both (ours first, then theirs).
  public static func codexConnect(_ text: String?, helper: String, chain: Bool = false) throws(Failure) -> String {
    let text = text ?? ""
    guard let found = try TOMLNotify.find(text) else {
      return codexNotifyLine(helper: helper) + "\n" + text   // top of the file: always top-level
    }
    let v = found.value
    let new: [String]
    if isOurNotify(v) { new = codexNotify(helper: helper) }
    else if let theirs = chained(v) { new = chainNotify(helper: helper, theirs) }
    else if chain { new = chainNotify(helper: helper, v) }
    else { throw .notifyTaken(v) }
    return TOMLNotify.replacing(found, with: new, in: text)
  }

  /// config.toml without our notify: removed, or put back to the user's own program if we chained it.
  public static func codexDisconnect(_ text: String) throws(Failure) -> (text: String, removed: Bool) {
    guard let found = try TOMLNotify.find(text) else { return (text, false) }
    if isOurNotify(found.value) { return (TOMLNotify.removing(found, in: text), true) }
    if let theirs = chained(found.value) { return (TOMLNotify.replacing(found, with: theirs, in: text), true) }
    return (text, false)
  }

  /// Points our notify at `helper`; nil if there is nothing of ours to update.
  public static func codexRefresh(_ text: String, helper: String) -> String? {
    guard let found = try? TOMLNotify.find(text) else { return nil }
    let new: [String]
    if isOurNotify(found.value) { new = codexNotify(helper: helper) }
    else if let theirs = chained(found.value) { new = chainNotify(helper: helper, theirs) }
    else { return nil }
    return new == found.value ? nil : TOMLNotify.replacing(found, with: new, in: text)
  }

  public static func codexConnected(_ text: String) -> Bool {
    guard let v = (try? TOMLNotify.find(text))?.value else { return false }
    return isOurNotify(v) || chained(v) != nil
  }

  static func isOurNotify(_ v: [String]) -> Bool { v.count == 2 && isOurs(v[0]) && v[1] == "codex" }
  static func chainNotify(helper: String, _ theirs: [String]) -> [String] { ["/bin/sh", "-c", chainScript, helper] + theirs }
  /// The user's own notify inside our chain, or nil if `v` isn't our chain.
  static func chained(_ v: [String]) -> [String]? {
    v.count > 4 && v[0] == "/bin/sh" && v[1] == "-c" && v[2] == chainScript && isOurs(v[3]) ? Array(v[4...]) : nil
  }
}

// MARK: - TOML: the top-level `notify` array only

/// Finds and edits one key in a TOML file without rewriting the rest: a scanner that knows strings, comments and
/// brackets well enough to tell a top-level `notify = [...]` from text inside strings, arrays or tables.
enum TOMLNotify {
  struct Found { var line: Int; var key: Int; var end: Int; var lineEnd: Int; var value: [String] }   // UTF-8 offsets

  /// The top-level notify (before the first table header), nil if there is none; throws if the file can't be scanned
  /// or notify isn't an array of strings.
  static func find(_ text: String) throws(AgentSetup.Failure) -> Found? {
    let b = Array(text.utf8), n = b.count
    var i = 0, depth = 0, lineStart = 0, fresh = true   // fresh: nothing but whitespace yet on this line (at depth 0)
    while i < n {
      let c = b[i]
      switch c {
      case 10: i += 1; if depth == 0 { lineStart = i; fresh = true }
      case 32, 9, 13: i += 1
      case 35: while i < n && b[i] != 10 { i += 1 }                                  // # comment
      case 34, 39: i = try skipString(b, i); fresh = false                           // " or '
      case 91 where depth == 0 && fresh: return nil                                   // [table]: top level ends
      case 91, 123: depth += 1; i += 1; fresh = false
      case 93, 125: depth -= 1; i += 1; fresh = false; if depth < 0 { throw .invalid }
      default:
        if depth == 0 && fresh && isBare(c) {
          let k = i
          while i < n && isBare(b[i]) { i += 1 }
          var j = i
          while j < n && (b[j] == 32 || b[j] == 9) { j += 1 }
          if String(decoding: b[k..<i], as: UTF8.self) == "notify" && j < n && b[j] == 61 {   // =
            j += 1
            while j < n && (b[j] == 32 || b[j] == 9) { j += 1 }
            let (value, end) = try parseArray(b, j)
            var e = end
            while e < n && b[e] != 10 { e += 1 }
            return Found(line: lineStart, key: k, end: end, lineEnd: min(n, e + 1), value: value)
          }
          fresh = false
        } else { i += 1; fresh = false }
      }
    }
    return nil
  }

  static func array(_ v: [String]) -> String { "[" + v.map(basic).joined(separator: ", ") + "]" }
  static func replacing(_ f: Found, with v: [String], in text: String) -> String {
    let b = Array(text.utf8)
    return String(decoding: b[..<f.key], as: UTF8.self) + "notify = " + array(v) + String(decoding: b[f.end...], as: UTF8.self)
  }
  static func removing(_ f: Found, in text: String) -> String {
    let b = Array(text.utf8)
    return String(decoding: b[..<f.line] + b[f.lineEnd...], as: UTF8.self)
  }

  static func basic(_ s: String) -> String {
    var o = "\""
    for u in s.unicodeScalars {
      switch u {
      case "\"": o += "\\\""; case "\\": o += "\\\\"; case "\n": o += "\\n"; case "\t": o += "\\t"; case "\r": o += "\\r"
      case _ where u.value < 0x20 || u.value == 0x7F: o += String(format: "\\u%04X", u.value)
      default: o.unicodeScalars.append(u)
      }
    }
    return o + "\""
  }

  private static func isBare(_ c: UInt8) -> Bool { (65...90).contains(c) || (97...122).contains(c) || (48...57).contains(c) || c == 95 || c == 45 }

  /// Index just after the string starting at `i` (basic, literal, or their multi-line forms).
  private static func skipString(_ b: [UInt8], _ i: Int) throws(AgentSetup.Failure) -> Int {
    let q = b[i], n = b.count
    let triple = i + 2 < n && b[i + 1] == q && b[i + 2] == q
    var j = i + (triple ? 3 : 1)
    while j < n {
      if q == 34 && b[j] == 92 { j += 2; continue }                                   // \ escape in basic strings
      if b[j] == q && (!triple || (j + 2 < n && b[j + 1] == q && b[j + 2] == q)) {
        j += triple ? 3 : 1
        while triple && j < n && b[j] == q { j += 1 }                                 // up to two quotes may end the content
        return j
      }
      if !triple && b[j] == 10 { throw .invalid }
      j += 1
    }
    throw .invalid
  }

  /// `[ "a", 'b', ]` (comments and new lines allowed): the strings and the index after `]`.
  private static func parseArray(_ b: [UInt8], _ start: Int) throws(AgentSetup.Failure) -> ([String], Int) {
    let n = b.count
    guard start < n, b[start] == 91 else { throw .invalid }
    var i = start + 1, out: [String] = [], needComma = false
    func skip() { while i < n { if [32, 9, 10, 13].contains(b[i]) { i += 1 } else if b[i] == 35 { while i < n && b[i] != 10 { i += 1 } } else { break } } }
    while true {
      skip()
      guard i < n else { throw .invalid }
      if b[i] == 93 { return (out, i + 1) }
      if needComma { guard b[i] == 44 else { throw .invalid }; i += 1; needComma = false; continue }
      guard b[i] == 34 || b[i] == 39, !(i + 2 < n && b[i + 1] == b[i] && b[i + 2] == b[i]) else { throw .invalid }   // single-line strings only
      let end = try skipString(b, i)
      let body = String(decoding: b[(i + 1)..<(end - 1)], as: UTF8.self)
      guard let s = b[i] == 39 ? body : unescape(body) else { throw .invalid }
      out.append(s); i = end; needComma = true
    }
  }

  private static func unescape(_ s: String) -> String? {
    var o = "", it = s.unicodeScalars.makeIterator()
    while let c = it.next() {
      guard c == "\\" else { o.unicodeScalars.append(c); continue }
      switch it.next() {
      case "\""?: o += "\""; case "\\"?: o += "\\"; case "n"?: o += "\n"; case "t"?: o += "\t"; case "r"?: o += "\r"
      case "b"?: o += "\u{08}"; case "f"?: o += "\u{0C}"; case "e"?: o += "\u{1B}"
      case let u? where u == "u" || u == "U":
        var hex = ""
        for _ in 0..<(u == "u" ? 4 : 8) { guard let h = it.next() else { return nil }; hex.unicodeScalars.append(h) }
        guard let v = UInt32(hex, radix: 16), let sc = Unicode.Scalar(v) else { return nil }
        o.unicodeScalars.append(sc)
      default: return nil
      }
    }
    return o
  }
}

// MARK: - JSON that keeps key order and number spelling

typealias JSONObject = [(String, JSONValue)]

/// A JSON value whose objects keep their key order and whose numbers, true, false and null keep their exact text, so a
/// rewritten settings.json differs from the original only where we changed it (and in whitespace: 2-space indent).
indirect enum JSONValue {
  case object(JSONObject), array([JSONValue]), string(String), raw(String)

  var array: [JSONValue]? { if case .array(let a) = self { a } else { nil } }
  var object: JSONObject? { if case .object(let o) = self { o } else { nil } }
  func string(_ key: String) -> String? { if case .string(let s)? = object?.first(where: { $0.0 == key })?.1 { s } else { nil } }
  func setting(_ key: String, _ v: JSONValue) -> JSONValue { guard var o = object else { return self }; o.set(key, v); return .object(o) }
  func mapHandlers(_ f: (JSONValue) -> JSONValue) -> JSONValue {
    guard case .array(let hs)? = object?.first(where: { $0.0 == "hooks" })?.1 else { return self }
    return setting("hooks", .array(hs.map(f)))
  }

  /// Strict JSON (RFC 8259); nil on anything else, including trailing text.
  static func parse(_ text: String) -> JSONValue? {
    var p = Parser(b: Array(text.utf8))
    guard let v = p.value(depth: 0) else { return nil }
    p.ws()
    return p.i == p.b.count ? v : nil
  }

  func text(newline: Bool = true) -> String {
    var o = ""
    write(&o, indent: "")
    return newline ? o + "\n" : o
  }
  private func write(_ o: inout String, indent: String) {
    let inner = indent + "  "
    switch self {
    case .raw(let r): o += r
    case .string(let s): o += Self.quote(s)
    case .array(let a):
      guard !a.isEmpty else { o += "[]"; return }
      o += "[\n"
      for (k, v) in a.enumerated() { o += inner; v.write(&o, indent: inner); o += k < a.count - 1 ? ",\n" : "\n" }
      o += indent + "]"
    case .object(let m):
      guard !m.isEmpty else { o += "{}"; return }
      o += "{\n"
      for (k, kv) in m.enumerated() { o += inner + Self.quote(kv.0) + ": "; kv.1.write(&o, indent: inner); o += k < m.count - 1 ? ",\n" : "\n" }
      o += indent + "}"
    }
  }
  static func quote(_ s: String) -> String {
    var o = "\""
    for u in s.unicodeScalars {
      switch u {
      case "\"": o += "\\\""; case "\\": o += "\\\\"; case "\n": o += "\\n"; case "\r": o += "\\r"; case "\t": o += "\\t"
      case _ where u.value < 0x20: o += String(format: "\\u%04x", u.value)
      default: o.unicodeScalars.append(u)
      }
    }
    return o + "\""
  }

  private struct Parser {
    let b: [UInt8]
    var i = 0
    mutating func ws() { while i < b.count, [32, 9, 10, 13].contains(b[i]) { i += 1 } }
    mutating func value(depth: Int) -> JSONValue? {
      ws()
      guard i < b.count, depth < 256 else { return nil }
      switch b[i] {
      case 123:   // {
        i += 1; var m: JSONObject = []
        ws(); if i < b.count, b[i] == 125 { i += 1; return .object(m) }
        while true {
          ws()
          guard i < b.count, b[i] == 34, let k = string() else { return nil }
          ws(); guard i < b.count, b[i] == 58 else { return nil }; i += 1
          guard let v = value(depth: depth + 1) else { return nil }
          m.set(k, v)   // a repeated key: the last one wins, as in JavaScript
          ws(); guard i < b.count else { return nil }
          if b[i] == 44 { i += 1; continue }
          if b[i] == 125 { i += 1; return .object(m) }
          return nil
        }
      case 91:    // [
        i += 1; var a: [JSONValue] = []
        ws(); if i < b.count, b[i] == 93 { i += 1; return .array(a) }
        while true {
          guard let v = value(depth: depth + 1) else { return nil }
          a.append(v)
          ws(); guard i < b.count else { return nil }
          if b[i] == 44 { i += 1; continue }
          if b[i] == 93 { i += 1; return .array(a) }
          return nil
        }
      case 34: return string().map(JSONValue.string)
      default:
        for word in ["true", "false", "null"] where b[i...].starts(with: word.utf8) { i += word.utf8.count; return .raw(word) }
        return number()
      }
    }
    mutating func number() -> JSONValue? {
      let s = i
      func digits() -> Int { let d = i; while i < b.count, (48...57).contains(b[i]) { i += 1 }; return i - d }
      if i < b.count, b[i] == 45 { i += 1 }
      if i < b.count, b[i] == 48 { i += 1 } else { guard digits() > 0 else { return nil } }   // no leading zeros
      if i < b.count, b[i] == 46 { i += 1; guard digits() > 0 else { return nil } }
      if i < b.count, b[i] == 101 || b[i] == 69 {
        i += 1; if i < b.count, b[i] == 43 || b[i] == 45 { i += 1 }
        guard digits() > 0 else { return nil }
      }
      return .raw(String(decoding: b[s..<i], as: UTF8.self))
    }
    mutating func string() -> String? {
      i += 1
      var out = [UInt8](), pendingHigh: UInt32?
      func scalar(_ v: UInt32) -> Bool {
        guard let u = Unicode.Scalar(v) else { return false }
        out.append(contentsOf: Array(String(u).utf8)); return true
      }
      while i < b.count {
        let c = b[i]
        if c == 34 { i += 1; return pendingHigh == nil ? String(bytes: out, encoding: .utf8) : nil }
        if c < 0x20 { return nil }
        if c != 92 { guard pendingHigh == nil else { return nil }; out.append(c); i += 1; continue }
        i += 1; guard i < b.count else { return nil }
        let e = b[i]; i += 1
        if e == 117 {   // \uXXXX, surrogate pairs joined
          guard i + 4 <= b.count, let v = UInt32(String(decoding: b[i..<(i + 4)], as: UTF8.self), radix: 16) else { return nil }
          i += 4
          if let h = pendingHigh {
            guard (0xDC00...0xDFFF).contains(v), scalar(0x10000 + ((h - 0xD800) << 10) + (v - 0xDC00)) else { return nil }
            pendingHigh = nil
          } else if (0xD800...0xDBFF).contains(v) { pendingHigh = v }
          else { guard scalar(v) else { return nil } }
          continue
        }
        guard pendingHigh == nil else { return nil }
        switch e {
        case 34: out.append(34); case 92: out.append(92); case 47: out.append(47)
        case 98: out.append(8); case 102: out.append(12); case 110: out.append(10); case 114: out.append(13); case 116: out.append(9)
        default: return nil
        }
      }
      return nil
    }
  }
}

extension [(String, JSONValue)] {
  /// Replaces the value in place (keeps the key's position) or appends it.
  mutating func set(_ key: String, _ v: JSONValue) {
    if let k = firstIndex(where: { $0.0 == key }) { self[k].1 = v } else { append((key, v)) }
  }
}
