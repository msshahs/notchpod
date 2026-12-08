import AppKit
import ImageIO
import NotchpodCore
import UniformTypeIdentifiers

/// The shelf: files dropped on the notch (or kept from a Pocket). Each is an app-scoped security-scoped bookmark,
/// so the shelf survives a relaunch. Access is held only while the file is on the shelf.
@MainActor final class ShelfStore {
  let app: AppModel
  private let d = UserDefaults.standard
  private let key = "shelfBookmarks"
  private var list = ShelfList()
  private var bookmarks: [String: Data] = [:]
  private var accessing: [String: URL] = [:]

  init(app: AppModel) { self.app = app }

  func load() {
    let stored = d.array(forKey: key) as? [Data] ?? []
    var paths: [String] = []
    for data in stored {
      var stale = false
      guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], bookmarkDataIsStale: &stale) else { continue }
      _ = url.startAccessingSecurityScopedResource()
      guard FileManager.default.fileExists(atPath: url.path) else { url.stopAccessingSecurityScopedResource(); continue }   // moved to Trash or deleted
      accessing[url.path] = url
      bookmarks[url.path] = stale ? ((try? url.bookmarkData(options: [.withSecurityScope])) ?? data) : data
      paths.append(url.path)
    }
    list = ShelfList(paths: paths)
    publish()
  }

  /// Returns how many files it could keep (a file it can't bookmark is left out).
  @discardableResult func add(_ urls: [URL]) -> Int {
    var added: [String] = []
    for u in urls {
      // The drop's sandbox extension lets us bookmark the file; without it we can't keep it across launches.
      guard let data = try? u.bookmarkData(options: [.withSecurityScope]) else { log.error("shelf: no bookmark for a dropped file"); continue }
      bookmarks[u.path] = data
      if accessing[u.path] == nil, u.startAccessingSecurityScopedResource() { accessing[u.path] = u }
      added.append(u.path)
    }
    for p in list.add(added) { drop(p) }
    publish()
    return added.count
  }

  func remove(_ path: String) { list.remove(path); drop(path); publish() }
  func clear() { for p in list.paths { drop(p) }; list.clear(); publish() }

  private func drop(_ p: String) {
    accessing.removeValue(forKey: p)?.stopAccessingSecurityScopedResource()
    bookmarks[p] = nil
  }

  private func publish() {
    d.set(list.paths.compactMap { bookmarks[$0] }, forKey: key)
    app.shelf = list.paths.map { ShelfFile(url: accessing[$0] ?? URL(fileURLWithPath: $0)) }
  }
}

/// Folders the user allowed (NSOpenPanel), kept as app-scoped bookmarks: Convert saves a copy beside the original
/// only inside one of these (Daisywheel's model). Access is started at load and held while the app runs.
@MainActor final class FolderGrants {
  private(set) var folders: [URL] = []
  private let key = "folderGrants"

  func load() {
    folders.forEach { $0.stopAccessingSecurityScopedResource() }
    folders = []
    var kept: [Data] = []
    for data in UserDefaults.standard.array(forKey: key) as? [Data] ?? [] {
      var stale = false
      guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], bookmarkDataIsStale: &stale) else { continue }
      _ = url.startAccessingSecurityScopedResource()
      folders.append(url)
      kept.append(stale ? ((try? url.bookmarkData(options: [.withSecurityScope])) ?? data) : data)
    }
    UserDefaults.standard.set(kept, forKey: key)
  }

  func covering(_ folder: URL) -> URL? { grantCovering(folder, in: folders) }

  /// Asks for `folder` (or a parent) with an open panel, without blocking: `done(true)` once it is covered. Never
  /// `runModal`: when macOS can't show the panel (its service refuses a process whose app was replaced on disk), a
  /// modal waited 10 s per try with the whole app frozen.
  func ask(for folder: URL, done: @escaping @MainActor (Bool) -> Void) {
    let open = NSOpenPanel()
    open.directoryURL = folder
    open.canChooseDirectories = true; open.canChooseFiles = false; open.allowsMultipleSelection = false
    open.prompt = "Allow"
    open.message = "Allow Notchpod to save converted copies in this folder (or choose your Home folder to allow all of them). Originals are never changed."
    NSApp.activate()
    open.begin { r in
      MainActor.assumeIsolated {
        if r == .OK, let url = open.url, let data = try? url.bookmarkData(options: [.withSecurityScope]) {
          UserDefaults.standard.set((UserDefaults.standard.array(forKey: self.key) as? [Data] ?? []) + [data], forKey: self.key)
          self.load()
        }
        done(self.covering(folder) != nil)
      }
    }
  }

  func removeAll() { UserDefaults.standard.removeObject(forKey: key); load() }
}

/// Image conversion with ImageIO, in-process (no Homebrew tools, no network). Colour profile and metadata are
/// carried by `CGImageDestinationAddImageFromSource`. Writes to a temporary name in the same folder, then moves
/// it into place without overwriting anything.
enum Converter {
  enum Failure: Error { case unreadable, unwritable }

  static func convert(_ src: URL, to f: ConvertFormat) throws -> URL {
    let fm = FileManager.default
    let out = convertedURL(for: src, to: f) { fm.fileExists(atPath: $0.path) }
    guard let source = CGImageSourceCreateWithURL(src as CFURL, nil), CGImageSourceGetCount(source) > 0 else { throw Failure.unreadable }
    let tmp = out.deletingLastPathComponent().appendingPathComponent(".notchpod-\(UUID().uuidString).\(f.rawValue)")
    guard let dest = CGImageDestinationCreateWithURL(tmp as CFURL, f.uti as CFString, 1, nil) else { throw Failure.unwritable }
    let opts: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.9]
    CGImageDestinationAddImageFromSource(dest, source, 0, opts as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { try? fm.removeItem(at: tmp); throw Failure.unwritable }
    do { try fm.moveItem(at: tmp, to: out) } catch { try? fm.removeItem(at: tmp); throw Failure.unwritable }
    return out
  }
}
