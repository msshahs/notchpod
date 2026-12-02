import Foundation

// MARK: Quick notes: several plain-text notes, most recently edited first

public struct Note: Codable, Equatable, Identifiable, Sendable {
  public var id: UUID
  public var text: String
  public var created: Date
  public var edited: Date

  public init(id: UUID = UUID(), text: String = "", created: Date, edited: Date? = nil) {
    self.id = id; self.text = text; self.created = created; self.edited = edited ?? created
  }

  /// The first line with something on it (trimmed), or "New Note".
  public var title: String {
    let line = text.split(whereSeparator: \.isNewline).lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
    return line.map { String($0.prefix(80)) } ?? "New Note"
  }
  public var isBlank: Bool { text.allSatisfy { $0.isWhitespace || $0.isNewline } }
}

/// The notes, newest edit first, and which one the island shows. Deleting keeps the note for `undoSeconds` so it can
/// come back. Persisted as JSON (`encoded()` / `decode`); the one-note `notes.txt` of 1.1 migrates into note 1.
public struct NotesStore: Codable, Equatable, Sendable {
  public static let limit = 20_000          // characters per note
  public static let undoSeconds = 5.0

  public private(set) var notes: [Note] = []
  public private(set) var currentID: UUID?
  public private(set) var deleted: Deleted?

  public struct Deleted: Equatable, Sendable {
    public let note: Note
    public let at: Date
  }

  public init(notes: [Note] = [], currentID: UUID? = nil) {
    self.notes = notes.sorted { $0.edited > $1.edited }
    self.currentID = currentID.flatMap { id in self.notes.contains { $0.id == id } ? id : nil } ?? self.notes.first?.id
  }

  public var current: Note? { currentID.flatMap { id in notes.first { $0.id == id } } }
  /// 0-based place of the current note in the list.
  public var index: Int? { currentID.flatMap { id in notes.firstIndex { $0.id == id } } }
  /// "2 of 5" (nil while there are no notes).
  public var position: String? { index.map { "\($0 + 1) of \(notes.count)" } }

  /// A new note, made current. An existing blank note is reused instead, so + never piles up empty notes.
  @discardableResult
  public mutating func add(now: Date) -> UUID {
    if let blank = notes.first(where: \.isBlank) { currentID = blank.id; return blank.id }
    let n = Note(created: now)
    notes.insert(n, at: 0)
    currentID = n.id
    return n.id
  }

  /// Typing into the current note (creates one when there is none). Edited notes move to the top.
  public mutating func setText(_ text: String, now: Date) {
    let text = String(text.prefix(Self.limit))
    if currentID == nil { guard !text.isEmpty else { return }; add(now: now) }
    guard let id = currentID else { return }
    update(id, now: now) { $0.text = text }
  }

  /// The title is the first line: renaming replaces that line and keeps the rest.
  public mutating func rename(_ id: UUID, to title: String, now: Date) {
    let title = title.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    guard !title.isEmpty else { return }
    update(id, now: now) { n in
      var lines = n.text.components(separatedBy: "\n")
      if let i = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) { lines[i] = title } else { lines = [title] }
      n.text = String(lines.joined(separator: "\n").prefix(Self.limit))
    }
  }

  private mutating func update(_ id: UUID, now: Date, _ change: (inout Note) -> Void) {
    guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
    var n = notes[i]
    let before = n.text
    change(&n)
    guard n.text != before else { return }
    n.edited = now
    notes.remove(at: i)
    notes.insert(n, at: 0)
  }

  /// Removes a note (kept for Undo). The current note moves to its neighbour in the list.
  public mutating func delete(_ id: UUID, now: Date) {
    guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
    let n = notes.remove(at: i)
    if n.isBlank { deleted = nil } else { deleted = Deleted(note: n, at: now) }   // nothing to bring back
    if currentID == id { currentID = notes.isEmpty ? nil : notes[min(i, notes.count - 1)].id }
  }

  public func canUndo(now: Date) -> Bool { deleted.map { now.timeIntervalSince($0.at) <= Self.undoSeconds } ?? false }

  /// Brings the last deleted note back (within `undoSeconds`) in its place by edit time, and shows it.
  @discardableResult
  public mutating func undoDelete(now: Date) -> Bool {
    guard canUndo(now: now), let n = deleted?.note else { deleted = nil; return false }
    deleted = nil
    notes.insert(n, at: notes.firstIndex { $0.edited < n.edited } ?? notes.count)
    currentID = n.id
    return true
  }
  public mutating func expireUndo() { deleted = nil }

  public mutating func deleteAll() { notes = []; currentID = nil; deleted = nil }

  public mutating func select(_ id: UUID) { if notes.contains(where: { $0.id == id }) { currentID = id } }

  /// ‹ (-1) and › (+1): the neighbour in the list, no wrap-around. False at either end.
  @discardableResult
  public mutating func flip(_ step: Int) -> Bool {
    guard let i = index, notes.indices.contains(i + step) else { return false }
    currentID = notes[i + step].id
    return true
  }

  /// File names for "Export all as .txt": the title without characters Finder can't use, unique in the folder.
  public var exportNames: [String] {
    var used = Set<String>()
    return notes.map { n in
      var base = n.title.map { "/:\\".contains($0) ? "-" : $0 }.reduce(into: "") { $0.append($1) }
      while base.hasPrefix(".") { base.removeFirst() }
      base = String(base.prefix(60)).trimmingCharacters(in: .whitespaces)
      if base.isEmpty { base = "Note" }
      var name = base + ".txt", k = 2
      while used.contains(name.lowercased()) { name = "\(base) \(k).txt"; k += 1 }
      used.insert(name.lowercased())
      return name
    }
  }

  // MARK: Persistence (the pending Undo is not saved: a delete is final once Notchpod quits)

  private enum CodingKeys: String, CodingKey { case version, notes, current }
  public init(from d: Decoder) throws {
    let c = try d.container(keyedBy: CodingKeys.self)
    self.init(notes: try c.decode([Note].self, forKey: .notes), currentID: try c.decodeIfPresent(UUID.self, forKey: .current))
  }
  public func encode(to e: Encoder) throws {
    var c = e.container(keyedBy: CodingKeys.self)
    try c.encode(1, forKey: .version)
    try c.encode(notes, forKey: .notes)
    try c.encodeIfPresent(currentID, forKey: .current)
  }

  public func encoded() throws -> Data {
    let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]
    return try e.encode(self)
  }
  /// nil when the data isn't a notes file (the caller keeps the unreadable file instead of overwriting it).
  public static func decode(_ data: Data) -> NotesStore? {
    let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
    return try? d.decode(NotesStore.self, from: data)
  }
  /// The 1.1 single note (`notes.txt`) as note 1; an empty file gives no notes.
  public static func migrated(legacy text: String, date: Date) -> NotesStore {
    text.isEmpty ? NotesStore() : NotesStore(notes: [Note(text: String(text.prefix(limit)), created: date)])
  }
}
