import Foundation
import Testing
@testable import NotchpodCore

private let helper = "/Applications/Notchpod.app/Contents/Helpers/notchpod-agent"
private let moved = "/Users/u/Downloads/Notchpod 2.app/Contents/Helpers/notchpod-agent"

@Suite struct ClaudeSetupTests {
  let existing = """
    {
      "model": "opus",
      "permissions": { "allow": ["Bash(ls:*)"], "deny": [] },
      "hooks": {
        "PreToolUse": [{ "matcher": "Bash", "hooks": [{ "type": "command", "command": "~/bin/guard.sh", "timeout": 1.50 }] }],
        "Stop": [{ "hooks": [{ "type": "command", "command": "say done" }] }]
      },
      "zeta": null, "big": 12345678901234567890, "esc": "a\\"b\\u00e9\\ud83d\\ude00"
    }
    """

  @Test func connectKeepsEverythingElse() throws {
    let out = try AgentSetup.claudeConnect(existing, helper: helper)
    let o = try #require(JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any])
    #expect(o["model"] as? String == "opus")
    #expect(((o["permissions"] as? [String: Any])?["allow"] as? [String]) == ["Bash(ls:*)"])
    #expect(o["esc"] as? String == "a\"bé😀")
    #expect(out.contains("12345678901234567890") && out.contains("1.50"))              // numbers keep their spelling
    let keys = ["\"model\"", "\"permissions\"", "\"hooks\"", "\"zeta\"", "\"big\""].map { out.range(of: $0)!.lowerBound }
    #expect(keys == keys.sorted())                                                     // key order kept
    let hooks = try #require(o["hooks"] as? [String: [[String: Any]]])
    #expect(Set(hooks.keys) == Set(AgentSetup.claudeEvents))
    #expect(hooks["PreToolUse"]?.count == 2 && hooks["Stop"]?.count == 2)              // theirs first, then ours
    #expect(out.contains("~/bin/guard.sh") && out.contains("say done"))
    #expect(AgentSetup.claudeCommands(out).count == AgentSetup.claudeEvents.count)
    #expect(AgentSetup.claudeCommands(out).allSatisfy { $0 == AgentSetup.command(helper: helper, "claude") } && out.contains(#""timeout": 130"#))
  }

  @Test func idempotentAndReversible() throws {
    let once = try AgentSetup.claudeConnect(existing, helper: helper)
    #expect(try AgentSetup.claudeConnect(once, helper: helper) == once)
    let off = try AgentSetup.claudeDisconnect(once)
    #expect(off.removed == AgentSetup.claudeEvents.count)
    #expect(AgentSetup.claudeCommands(off.text).isEmpty)
    #expect(try AgentSetup.claudeConnect(off.text, helper: helper) == once)
    #expect(try AgentSetup.claudeDisconnect(off.text).removed == 0)
    // Their hooks survive; the events only we used are gone.
    let o = try #require(JSONSerialization.jsonObject(with: Data(off.text.utf8)) as? [String: Any])
    #expect(Set((o["hooks"] as? [String: Any])?.keys ?? [:].keys) == ["PreToolUse", "Stop"])
  }

  @Test func missingOrEmptyFileAndHooksOnlyOurs() throws {
    for start in [nil, "", "  \n", "{}"] as [String?] {
      let out = try AgentSetup.claudeConnect(start, helper: helper)
      #expect(AgentSetup.claudeCommands(out).count == AgentSetup.claudeEvents.count)
      #expect(try AgentSetup.claudeDisconnect(out).text.trimmingCharacters(in: .whitespacesAndNewlines) == "{}")                      // "hooks" goes when only ours were in it
    }
    #expect(AgentSetup.claudeSnippet(helper: helper) == (try AgentSetup.claudeConnect(nil, helper: helper)))
  }

  @Test func refusesWhatItDoesntUnderstand() {
    for bad in ["{", "[]", "{\"a\": 1,}", "// c\n{}", "{\"hooks\": []}", "{\"hooks\": {\"Stop\": {}}}", "{\"a\": 01}",
                "{\"a\": \"\\ud800\"}", "{} x", "{\"a\": tru}", "\"str\""] {
      #expect(throws: AgentSetup.Failure.invalid, "\(bad)") { try AgentSetup.claudeConnect(bad, helper: helper) }
    }
    #expect(throws: AgentSetup.Failure.invalid) { try AgentSetup.claudeDisconnect("{") }
    #expect(AgentSetup.claudeRefresh("{", helper: helper) == nil)
  }

  @Test func refreshMovesOnlyOurPaths() throws {
    var t = try AgentSetup.claudeConnect(existing, helper: moved)
    t = t.replacingOccurrences(of: "' claude; fi\"", with: "' claude --private; fi\"", options: [], range: t.range(of: "' claude; fi\""))
    let r = try #require(AgentSetup.claudeRefresh(t, helper: helper))
    #expect(!r.contains("Notchpod 2.app") && r.contains("~/bin/guard.sh") && AgentSetup.claudeCommands(r).contains(AgentSetup.command(helper: helper, "claude --private")))
    #expect(AgentSetup.claudeCommands(r).count == AgentSetup.claudeEvents.count)
    #expect(AgentSetup.claudeRefresh(r, helper: helper) == nil)                       // already right: no write
    #expect(AgentSetup.claudeRefresh(existing, helper: helper) == nil)                // nothing of ours
    #expect(AgentSetup.refreshed(command: "/Old/Notchpod.app/Contents/Helpers/notchpod-agent claude", helper: helper) == AgentSetup.command(helper: helper, "claude"))
    #expect(AgentSetup.refreshed(command: "~/bin/guard.sh", helper: helper) == nil)
  }

  /// A 1.0 connection (9 events, `--private` added by hand) gets the sub-agent hooks on launch, same command; Disconnect
  /// still removes exactly ours.
  @Test func refreshAddsNewEventsToAnExistingConnection() throws {
    var old = try AgentSetup.claudeConnect(existing, helper: helper)
    old = old.replacingOccurrences(of: "' claude; fi\"", with: "' claude --private; fi\"")
    var o = try #require(JSONSerialization.jsonObject(with: Data(old.utf8)) as? [String: Any])
    var hooks = try #require(o["hooks"] as? [String: Any])
    hooks["SubagentStart"] = nil; hooks["SubagentStop"] = nil; o["hooks"] = hooks
    old = String(decoding: try JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]), as: UTF8.self)
    #expect(AgentSetup.claudeCommands(old).count == AgentSetup.claudeEvents.count - 2)
    let up = try #require(AgentSetup.claudeRefresh(old, helper: helper))
    let cmds = AgentSetup.claudeCommands(up)
    #expect(cmds.count == AgentSetup.claudeEvents.count && cmds.allSatisfy { $0 == AgentSetup.command(helper: helper, "claude --private") })
    #expect(up.contains("~/bin/guard.sh") && up.contains("say done"))
    #expect(AgentSetup.claudeRefresh(up, helper: helper) == nil)                 // up to date: no write
    #expect(try AgentSetup.claudeDisconnect(up).removed == AgentSetup.claudeEvents.count)
  }

  @Test func quotesAwkwardPaths() {
    #expect(AgentSetup.quoted("/A/It's.app") == #"'/A/It'\''s.app'"#)
  }
}

@Suite struct CodexSetupTests {
  let config = """
    # my config
    model = "o4"
    approval_policy = 'on-request'
    paths = [
      "a]", # tricky
      'b[',
    ]
    note = \"\"\"
    notify = ["not", "this"]
    [fake]
    \"\"\"

    [tui]
    notify = ["inside", "a table"]
    """

  @Test func addsAtTopLevelAndRemoves() throws {
    let out = try AgentSetup.codexConnect(config, helper: helper)
    #expect(out == "notify = [\"\(helper)\", \"codex\"]\n" + config)
    #expect(AgentSetup.codexConnected(out) && !AgentSetup.codexConnected(config))
    #expect(try AgentSetup.codexConnect(out, helper: helper) == out)                  // idempotent
    let off = try AgentSetup.codexDisconnect(out)
    #expect(off.removed && off.text == config)
    #expect(try !AgentSetup.codexDisconnect(config).removed)
    #expect(try AgentSetup.codexConnect(nil, helper: helper) == "notify = [\"\(helper)\", \"codex\"]\n")
  }

  @Test func neverClobbersTheirNotify() throws {
    let theirs = "model = \"o4\"\nnotify = [\"python3\", \"/Users/u/notify.py\"] # mine\n\n[tui]\nx = 1\n"
    #expect(throws: AgentSetup.Failure.notifyTaken(["python3", "/Users/u/notify.py"])) { try AgentSetup.codexConnect(theirs, helper: helper) }
    let both = try AgentSetup.codexConnect(theirs, helper: helper, chain: true)
    #expect(both.contains("# mine") && both.contains("[tui]") && AgentSetup.codexConnected(both))
    let f = try #require(try TOMLNotify.find(both))
    #expect(f.value == ["/bin/sh", "-c", AgentSetup.chainScript, helper, "python3", "/Users/u/notify.py"])
    #expect(try AgentSetup.codexConnect(both, helper: helper) == both)                // already chained
    let r = try #require(AgentSetup.codexRefresh(both.replacingOccurrences(of: helper, with: moved), helper: helper))
    #expect(r == both)
    #expect(try AgentSetup.codexDisconnect(both).text == theirs)                      // their notify comes back as it was
  }

  @Test func refreshAndMultilineNotify() throws {
    let t = "notify = [\n  \"\(moved)\", # ours\n  'codex',\n]\nmodel = \"o4\"\n"
    #expect(try TOMLNotify.find(t)?.value == [moved, "codex"])
    #expect(AgentSetup.codexRefresh(t, helper: helper) == "notify = [\"\(helper)\", \"codex\"]\nmodel = \"o4\"\n")
    #expect(AgentSetup.codexRefresh("model = 1\n", helper: helper) == nil)
    #expect(try AgentSetup.codexDisconnect(t).text == "model = \"o4\"\n")
  }

  @Test func refusesWhatItCantScan() {
    for bad in ["notify = \"x\"\n", "notify = [1, 2]\n", "notify = [\"a\" \"b\"]\n", "s = \"open\nnotify = []", "x = ]\n", "notify = [\"\\q\"]\n"] {
      #expect(throws: AgentSetup.Failure.invalid, "\(bad)") { try AgentSetup.codexConnect(bad, helper: helper) }
    }
  }

  @Test func chainScriptRunsBoth() throws {
    // The chain passes the notify JSON to our helper, then runs their program with its own arguments + the JSON.
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("np-chain-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let ours = dir.appendingPathComponent("ours.sh"), log = dir.appendingPathComponent("log")
    try "#!/bin/sh\necho \"ours $*\" >> '\(log.path)'\n".write(to: ours, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ours.path)
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = ["-c", AgentSetup.chainScript, ours.path, "/bin/sh", "-c", "echo \"theirs $1\" >> '\(log.path)'", "x", #"{"type":"agent-turn-complete"}"#]
    try p.run(); p.waitUntilExit()
    #expect(try String(contentsOf: log, encoding: .utf8) == "ours codex {\"type\":\"agent-turn-complete\"}\ntheirs {\"type\":\"agent-turn-complete\"}\n")
  }
}

@Suite struct AgentConfigFileTests {
  func tempDir() throws -> URL {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("notchpod-cfg-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
  }
  func names(_ d: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? []).sorted() }

  @Test func unchangedFileIsNeverRewrittenOrBackedUp() throws {
    let d = try tempDir(); defer { try? FileManager.default.removeItem(at: d) }
    let f = d.appendingPathComponent("settings.json")
    let connected = try AgentSetup.claudeConnect("{\n  \"model\": \"opus\"\n}\n", helper: helper)
    try Data(connected.utf8).write(to: f)
    let before = try FileManager.default.attributesOfItem(atPath: f.path)
    for _ in 0..<3 {
      #expect(AgentConfigFile.apply(to: f) { t in AgentSetup.claudeRefresh(t!, helper: helper) } == .unchanged)
      #expect(AgentConfigFile.apply(to: f) { t throws(AgentSetup.Failure) in try AgentSetup.claudeConnect(t, helper: helper) } == .unchanged)
    }
    let after = try FileManager.default.attributesOfItem(atPath: f.path)
    #expect(names(d) == ["settings.json"])
    #expect(before[.systemFileNumber] as? Int == after[.systemFileNumber] as? Int)   // same inode: no atomic rewrite
    #expect(before[.modificationDate] as? Date == after[.modificationDate] as? Date)
  }

  @Test func keepsOnlyTheNewestOfOurBackups() throws {
    let d = try tempDir(); defer { try? FileManager.default.removeItem(at: d) }
    let f = d.appendingPathComponent("settings.json")
    try Data("{}\n".utf8).write(to: f)
    // Not ours, or not exactly our pattern: never deleted.
    let others = ["settings.json.bak", "settings.json.notchpod-backup-old", "settings.json.notchpod-backup-2026-11-29-12345",
                  "config.toml.notchpod-backup-2026-01-01-000000", "settings.json.notchpod-backup-2026-11-29-225047.txt"]
    for o in others { try Data("x".utf8).write(to: d.appendingPathComponent(o)) }
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    for k in 0..<5 {   // five real changes, a minute apart
      let r = AgentConfigFile.apply(to: f, now: t0.addingTimeInterval(Double(k) * 60)) { t in (t ?? "") + " " }
      #expect(r == .written(backup: AgentConfigFile.backupName("settings.json", date: t0.addingTimeInterval(Double(k) * 60))))
    }
    let ours = names(d).filter { AgentConfigFile.isBackup($0, of: "settings.json") }
    #expect(ours == (4..<5).map { AgentConfigFile.backupName("settings.json", date: t0.addingTimeInterval(Double($0) * 60)) })
    for o in others { #expect(names(d).contains(o)) }
    #expect(AgentConfigFile.pruneBackups(of: f) == 0)
  }

  @Test func codexToo() throws {
    let d = try tempDir(); defer { try? FileManager.default.removeItem(at: d) }
    let f = d.appendingPathComponent("config.toml")
    try Data("model = \"o3\"\n".utf8).write(to: f)
    let connect = { (t: String?) throws(AgentSetup.Failure) -> String? in try AgentSetup.codexConnect(t, helper: helper) }
    guard case .written(let b?) = AgentConfigFile.apply(to: f, connect) else { Issue.record("not written"); return }
    #expect(AgentConfigFile.isBackup(b, of: "config.toml"))
    #expect(AgentConfigFile.apply(to: f, connect) == .unchanged)
    #expect(AgentConfigFile.apply(to: f) { t in AgentSetup.codexRefresh(t!, helper: helper) } == .unchanged)
    #expect(names(d).count == 2)
    #expect(AgentConfigFile.apply(to: f) { t in AgentSetup.codexRefresh(t!, helper: moved) } != .unchanged)   // the app moved: a real change
  }

  @Test func backupPattern() {
    #expect(AgentConfigFile.isBackup("settings.json.notchpod-backup-2026-11-29-225047", of: "settings.json"))
    #expect(!AgentConfigFile.isBackup("settings.json.notchpod-backup-2026-11-29-22504x", of: "settings.json"))
    #expect(!AgentConfigFile.isBackup("settings.json.notchpod-backup-2026-11-29-2250470", of: "settings.json"))
    #expect(!AgentConfigFile.isBackup("xsettings.json.notchpod-backup-2026-11-29-225047", of: "settings.json"))
  }
}

/// The 2026-12-08 incident: 1.1.0's launch refresh spliced the new path into the guarded command and wrote broken shell,
/// failing every Claude Code tool call. Our hooks are now always rewritten whole to one guarded form, checked with `sh -n`.
@Suite struct GuardedHookTests {
  let guarded = AgentSetup.command(helper: helper, "claude")
  /// A settings.json whose only Notchpod hooks use `command`, next to someone else's hooks (one of them not even valid shell).
  func settings(_ command: String, events: [String] = AgentSetup.claudeEvents) -> String {
    let ours = events.map { "\"\($0)\": [{ \"hooks\": [{ \"type\": \"command\", \"command\": \(JSONValue.quote(command)), \"timeout\": \($0 == "PermissionRequest" ? 130 : 5) }] }]" }
    return """
      {
        "model": "opus",
        "hooks": {
          "PreCompact": [{ "matcher": "auto", "hooks": [{ "type": "command", "command": "if [ -x ~/x ]; then ~/x; fi" }, { "type": "command", "command": "their 'broken" }] }],
          \(ours.joined(separator: ",\n    "))
        }
      }
      """
  }
  let theirs = ["if [ -x ~/x ]; then ~/x; fi", "their 'broken"]
  func all(_ t: String) -> [String] {
    let o = JSONValue.parse(t)!.object!.first { $0.0 == "hooks" }!.1.object!
    return o.flatMap { $0.1.array! }.flatMap { $0.object!.first { $0.0 == "hooks" }!.1.array! }.compactMap { $0.string("command") }
  }

  @Test func canonicalFormIsGuardedAndParses() {
    let p = "/Users/me/Documents/mac-apps/apps/notchpod/build/Notchpod.app/Contents/Helpers/notchpod-agent"
    #expect(AgentSetup.command(helper: p, "claude") == "if [ -x '\(p)' ]; then '\(p)' claude; fi")   // the exact guarded form
    for h in [helper, moved, "/A/It's \"odd\" $HOME `x`.app/Contents/Helpers/notchpod-agent"] {
      #expect(AgentSetup.parses(AgentSetup.command(helper: h, "claude --private")))
    }
    #expect(!AgentSetup.parses("'\(helper)'' ]; then '\(helper)' claude; fi"))                         // what 1.1.0 wrote
    #expect(AgentSetup.parses(#"for j; do :; done; "$0" codex "$j"; exec "$@""#) && AgentSetup.parses(AgentSetup.chainScript))
  }

  @Test func guardedFormAtTheSamePathIsLeftAlone() throws {
    let t = settings(guarded)
    #expect(AgentSetup.claudeRefresh(t, helper: helper) == nil)                                        // no write at all
    let connected = try AgentSetup.claudeConnect(t, helper: helper)
    #expect(try AgentSetup.claudeConnect(connected, helper: helper) == connected)
    #expect(AgentSetup.claudeRefresh(connected, helper: helper) == nil)
  }

  @Test func everyOlderOrDamagedFormBecomesCanonical() throws {
    let q = AgentSetup.quoted(moved)
    let forms = [
      "'\(helper)' claude",                                               // 1.0 plain form
      "\(helper) claude",                                                 // unquoted, by hand
      AgentSetup.command(helper: moved, "claude"),                        // the app moved
      "\(q)' ]; then \(q) claude; fi",                                    // 1.1.0's broken rewrite
      "'\(helper)'' ]; then '\(helper)' claude; fi",
    ]
    for f in forms {
      let r = try #require(AgentSetup.claudeRefresh(settings(f), helper: helper), "\(f)")
      #expect(AgentSetup.claudeCommands(r) == Array(repeating: guarded, count: AgentSetup.claudeEvents.count), "\(f)")
      #expect(all(r).filter { !$0.contains(AgentSetup.marker) } == theirs)                             // theirs untouched, even invalid
      #expect(AgentSetup.claudeRefresh(r, helper: helper) == nil)                                      // second launch: nothing
    }
    let priv = try #require(AgentSetup.claudeRefresh(settings("'\(moved)' claude --private"), helper: helper))
    #expect(Set(AgentSetup.claudeCommands(priv)) == [AgentSetup.command(helper: helper, "claude --private")])
  }

  @Test func addsMissingEventsInCanonicalForm() throws {
    let r = try #require(AgentSetup.claudeRefresh(settings("'\(helper)' claude", events: ["Stop"]), helper: helper))
    #expect(AgentSetup.claudeCommands(r).count == AgentSetup.claudeEvents.count && Set(AgentSetup.claudeCommands(r)) == [guarded])
  }

  @Test func nothingOfOursMeansNoChange() throws {
    let t = "{\n  \"hooks\": {\n    \"Stop\": [{ \"hooks\": [{ \"type\": \"command\", \"command\": \"their 'broken\" }] }]\n  }\n}\n"
    #expect(AgentSetup.claudeRefresh(t, helper: helper) == nil)
    #expect(try AgentSetup.claudeDisconnect(t).text == t)
  }

  /// A missing app: the hook exits 0 with no output, so the agent carries on. A present one gets its arguments.
  @Test func missingAppIsASilentNoOp() throws {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("np-guard-\(UUID().uuidString)/It's.app")
    defer { try? FileManager.default.removeItem(at: d.deletingLastPathComponent()) }
    let h = d.appendingPathComponent("Contents/Helpers/notchpod-agent")
    func run() throws -> (Int32, String) {
      let p = Process(), out = Pipe()
      p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", AgentSetup.command(helper: h.path, "claude --private")]
      p.standardOutput = out; p.standardError = out
      try p.run(); p.waitUntilExit()
      return (p.terminationStatus, String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
    }
    let gone = try run()
    #expect(gone.0 == 0 && gone.1 == "")
    try FileManager.default.createDirectory(at: h.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("#!/bin/sh\necho \"ran $*\"\n".utf8).write(to: h)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: h.path)
    let there = try run()
    #expect(there.0 == 0 && there.1 == "ran claude --private\n")
  }

  /// The file side: a damaged file is repaired once with one backup; the next launches change nothing.
  @Test func twoLaunchesGiveTheSameFile() throws {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("np-guard-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: d) }
    let f = d.appendingPathComponent("settings.json")
    try Data(settings("'\(helper)'' ]; then '\(helper)' claude; fi").utf8).write(to: f)
    let launch = { AgentConfigFile.apply(to: f) { t in t.flatMap { AgentSetup.claudeRefresh($0, helper: helper) } } }
    guard case .written(let b?) = launch() else { Issue.record("not repaired"); return }
    let once = try Data(contentsOf: f)
    #expect(launch() == .unchanged && launch() == .unchanged)
    #expect(try Data(contentsOf: f) == once)
    #expect(try FileManager.default.contentsOfDirectory(atPath: d.path).sorted() == ["settings.json", b])
  }
}
