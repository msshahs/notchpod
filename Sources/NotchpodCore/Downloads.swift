import Foundation

// MARK: Downloads in the notch
//
// The app watches one folder the user granted (normally ~/Downloads) with FSEvents (1 s latency: at most one wake-up
// a second while something is written there, none otherwise), lists its top level and hands the in-progress entries
// here. Browsers write a temporary name and rename it when done: Safari `name.download` (a package), Chrome / Edge /
// Brave / Arc `name.crdownload`, Firefox `name.part`, Opera `name.opdownload`.

public enum DownloadName {
  public static let suffixes = [".download", ".crdownload", ".part", ".opdownload"]

  /// The final file name for an in-progress entry, or nil if `file` is not one. Chrome's first name
  /// ("Unconfirmed 123456.crdownload") has no real name yet.
  public static func final(_ file: String) -> String? {
    guard !file.hasPrefix("."), let s = suffixes.first(where: { file.lowercased().hasSuffix($0) && file.count > $0.count }) else { return nil }
    return String(file.dropLast(s.count))
  }
  /// Finished files that appeared since the last listing. Fast downloads (and apps like Slack that write the final
  /// name directly) are done before a temporary file is ever seen, so new plain files count as downloads too.
  public static func arrived(previous: Set<String>, current: Set<String>) -> [String] {
    current.subtracting(previous).filter { !$0.hasPrefix(".") && final($0) == nil }.sorted()
  }
  public static func display(_ file: String) -> String? {
    guard let f = final(file) else { return nil }
    return f.hasPrefix("Unconfirmed ") && f.dropFirst(12).allSatisfy(\.isNumber) ? "Download" : f
  }
}

public struct DownloadItem: Equatable, Sendable, Identifiable {
  public var file: String          // the in-progress entry's name in the folder
  public var name: String          // what to show (the final name)
  public var bytes: Int64
  public var total: Int64?         // Safari tells (its package's Info.plist); the others don't
  public var rate: Double          // bytes per second, smoothed
  public var id: String { file }
  public init(file: String, name: String, bytes: Int64, total: Int64?, rate: Double) {
    self.file = file; self.name = name; self.bytes = bytes; self.total = total; self.rate = rate
  }
  public var fraction: Double? { total.flatMap { $0 > 0 ? min(1, Double(bytes) / Double($0)) : nil } }
}

public struct DownloadTracker: Equatable, Sendable {
  public struct Entry: Equatable, Sendable {
    public var file: String, bytes: Int64, total: Int64?
    public init(file: String, bytes: Int64, total: Int64? = nil) { self.file = file; self.bytes = bytes; self.total = total }
  }
  public private(set) var items: [DownloadItem] = []
  private var at: Date?
  public init() {}

  /// Feeds one listing of in-progress entries. Returns the final names of downloads that went away (finished or
  /// cancelled: the app checks whether the final file exists). Chrome's rename of its "Unconfirmed" entry carries the
  /// item over instead of finishing it.
  public mutating func update(_ entries: [Entry], now: Date) -> [String] {
    let dt = at.map { max(0.001, now.timeIntervalSince($0)) }
    at = now
    var next: [DownloadItem] = [], used = Set<String>()
    let gone = items.filter { o in !entries.contains { $0.file == o.file } }
    var renames = gone.filter { $0.name == "Download" }   // Chrome: "Unconfirmed 123.crdownload" → "name.crdownload"
    for e in entries {
      guard let name = DownloadName.display(e.file) else { continue }
      let prev = items.first { $0.file == e.file } ?? (renames.isEmpty ? nil : renames.removeFirst())
      var rate = 0.0
      if let prev, let dt { rate = prev.rate == 0 ? Double(max(0, e.bytes - prev.bytes)) / dt : 0.5 * prev.rate + 0.5 * Double(max(0, e.bytes - prev.bytes)) / dt }
      if let prev { used.insert(prev.file) }
      next.append(DownloadItem(file: e.file, name: name, bytes: e.bytes, total: e.total, rate: rate))
    }
    let finished = gone.filter { !used.contains($0.file) }.compactMap { DownloadName.final($0.file) }
    items = next
    return finished
  }
}

/// "12.4 MB", "830 KB" (decimal units, as Finder shows sizes).
public func byteText(_ b: Int64) -> String {
  let d = Double(b)
  if d >= 1e9 { return String(format: "%.1f GB", d / 1e9) }
  if d >= 1e6 { return String(format: d >= 1e8 ? "%.0f MB" : "%.1f MB", d / 1e6) }
  return "\(max(0, Int((d / 1e3).rounded()))) KB"
}
