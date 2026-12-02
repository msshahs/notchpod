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
    #expect(out.contains(#""command": "'\#(helper)' claude""#) && out.contains(#""timeout": 130"#))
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
    t = t.replacingOccurrences(of: "notchpod-agent' claude\"", with: "notchpod-agent' claude --private\"", options: [], range: t.range(of: "notchpod-agent' claude\""))
    let r = try #require(AgentSetup.claudeRefresh(t, helper: helper))
    #expect(!r.contains("Notchpod 2.app") && r.contains("~/bin/guard.sh") && r.contains("'\(helper)' claude --private"))
    #expect(AgentSetup.claudeCommands(r).count == AgentSetup.claudeEvents.count)
    #expect(AgentSetup.claudeRefresh(r, helper: helper) == nil)                       // already right: no write
    #expect(AgentSetup.claudeRefresh(existing, helper: helper) == nil)                // nothing of ours
    #expect(AgentSetup.refreshed(command: "/Old/Notchpod.app/Contents/Helpers/notchpod-agent claude", helper: helper) == "'\(helper)' claude")
    #expect(AgentSetup.refreshed(command: "~/bin/guard.sh", helper: helper) == nil)
  }

  /// A 1.0 connection (9 events, `--private` added by hand) gets the sub-agent hooks on launch, same command; Disconnect
  /// still removes exactly ours.
  @Test func refreshAddsNewEventsToAnExistingConnection() throws {
    var old = try AgentSetup.claudeConnect(existing, helper: helper)
    old = old.replacingOccurrences(of: "' claude\"", with: "' claude --private\"")
    var o = try #require(JSONSerialization.jsonObject(with: Data(old.utf8)) as? [String: Any])
    var hooks = try #require(o["hooks"] as? [String: Any])
    hooks["SubagentStart"] = nil; hooks["SubagentStop"] = nil; o["hooks"] = hooks
    old = String(decoding: try JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]), as: UTF8.self)
    #expect(AgentSetup.claudeCommands(old).count == AgentSetup.claudeEvents.count - 2)
    let up = try #require(AgentSetup.claudeRefresh(old, helper: helper))
    let cmds = AgentSetup.claudeCommands(up)
    #expect(cmds.count == AgentSetup.claudeEvents.count && cmds.allSatisfy { $0 == "'\(helper)' claude --private" })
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

  @Test func keepsTheNewestThreeOfOurBackupsOnly() throws {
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
    #expect(ours == (2..<5).map { AgentConfigFile.backupName("settings.json", date: t0.addingTimeInterval(Double($0) * 60)) })
    for o in others { #expect(names(d).contains(o)) }
    #expect(AgentConfigFile.pruneBackups(of: f) == 0)
    #expect(AgentConfigFile.pruneBackups(of: f, keep: 1) == 2)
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
