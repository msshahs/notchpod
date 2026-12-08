import Foundation

// MARK: Writing an agent's config file
//
// The file side of Connect / Disconnect / the launch refresh: back up, write atomically, keep the file's mode. A file
// whose text would not change is never touched (no backup, no write), and only the newest `keepBackups` backups of
// ours are kept.

public enum AgentConfigFile {
  public enum Result: Equatable { case unchanged, written(backup: String?), failed(AgentSetup.Failure?) }

  public static let keepBackups = 1
  static let backupTag = ".notchpod-backup-"

  /// `settings.json.notchpod-backup-2026-11-29-225047`.
  public static func backupName(_ file: String, date: Date) -> String {
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd-HHmmss"; f.locale = Locale(identifier: "en_US_POSIX")
    return file + backupTag + f.string(from: date)
  }

  /// Exactly our backup pattern for `file` (`<file>.notchpod-backup-yyyy-MM-dd-HHmmss`), nothing looser.
  public static func isBackup(_ name: String, of file: String) -> Bool {
    guard name.hasPrefix(file + backupTag) else { return false }
    let stamp = Array(name.dropFirst(file.count + backupTag.count).utf8)
    let dashes = [4, 7, 10]
    return stamp.count == 17 && stamp.indices.allSatisfy { dashes.contains($0) ? stamp[$0] == 45 : (48...57).contains(stamp[$0]) }
  }

  /// Applies `change` to the file's text (nil = no file yet); `change` returns nil or the same text for "nothing to do".
  /// Re-reads before writing: if the agent wrote the file meanwhile, starts over from its new contents (3 tries).
  public static func apply(to file: URL, now: Date = Date(), _ change: (String?) throws(AgentSetup.Failure) -> String?) -> Result {
    let fm = FileManager.default
    func read() -> (exists: Bool, data: Data?) { fm.fileExists(atPath: file.path) ? (true, try? Data(contentsOf: file)) : (false, nil) }
    for _ in 0..<3 {
      let before = read()
      if before.exists && before.data == nil { return .failed(nil) }
      var text: String?
      if let d = before.data { guard let t = String(data: d, encoding: .utf8) else { return .failed(.invalid) }; text = t }
      let new: String?
      do { new = try change(text) } catch { return .failed(error) }
      guard let new, new != text else { return .unchanged }
      guard read().data == before.data else { continue }
      var backup: String?
      if let d = before.data {
        let name = backupName(file.lastPathComponent, date: now)
        let url = file.deletingLastPathComponent().appendingPathComponent(name)
        // Same second as the last backup: that one already holds an older state of the file; keep it.
        if !fm.fileExists(atPath: url.path) {
          guard (try? d.write(to: url, options: .withoutOverwriting)) != nil else { return .failed(nil) }   // no backup, no write
        }
        backup = name
      }
      let mode = (try? fm.attributesOfItem(atPath: file.path))?[.posixPermissions]
      guard (try? Data(new.utf8).write(to: file, options: .atomic)) != nil else { return .failed(nil) }
      if let mode { try? fm.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path) }   // keep a private 0600 file private
      pruneBackups(of: file)
      return .written(backup: backup)
    }
    return .failed(nil)
  }

  /// Deletes our backups of `file` beyond the newest `keep` (the time stamp sorts by name). Returns how many went.
  @discardableResult public static func pruneBackups(of file: URL, keep: Int = keepBackups) -> Int {
    let dir = file.deletingLastPathComponent(), name = file.lastPathComponent, fm = FileManager.default
    let ours = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { isBackup($0, of: name) }.sorted(by: >)
    return ours.dropFirst(keep).filter { (try? fm.removeItem(at: dir.appendingPathComponent($0))) != nil }.count
  }
}
