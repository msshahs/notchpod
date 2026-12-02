import Foundation
import Testing
@testable import NotchpodCore

private let t0 = Date(timeIntervalSince1970: 2_000_000)
private func t(_ s: Double) -> Date { t0.addingTimeInterval(s) }

@Suite struct NotesTests {
  @Test func titleIsFirstNonBlankLine() {
    #expect(Note(text: "\n   \n  Shopping list  \nmilk", created: t0).title == "Shopping list")
    #expect(Note(text: "  \n", created: t0).title == "New Note")
    #expect(Note(text: String(repeating: "a", count: 200), created: t0).title.count == 80)
  }

  @Test func typingCreatesANoteAndOrdersByEdited() {
    var s = NotesStore()
    s.setText("", now: t0)
    #expect(s.notes.isEmpty)                              // nothing typed, nothing made
    s.setText("first", now: t(1))
    let a = s.currentID!
    let b = s.add(now: t(2)); s.setText("second", now: t(3))
    #expect(s.notes.map(\.id) == [b, a] && s.position == "1 of 2")
    s.select(a); s.setText("first, edited", now: t(4))
    #expect(s.notes.map(\.id) == [a, b] && s.current?.edited == t(4) && s.current?.created == t(1))
    s.setText("first, edited", now: t(9))
    #expect(s.current?.edited == t(4))                    // same text: not an edit
    s.setText(String(repeating: "x", count: NotesStore.limit + 10), now: t(10))
    #expect(s.current?.text.count == NotesStore.limit)
  }

  @Test func addReusesABlankNote() {
    var s = NotesStore()
    let a = s.add(now: t0)
    #expect(s.add(now: t(1)) == a && s.notes.count == 1)
    s.setText("x", now: t(2))
    #expect(s.add(now: t(3)) != a && s.notes.count == 2)
  }

  @Test func flipStopsAtTheEnds() {
    var s = NotesStore()
    for i in 0..<3 { s.add(now: t(Double(i))); s.setText("n\(i)", now: t(Double(i))) }   // n2, n1, n0
    let atTop = s.flip(-1)
    #expect(s.current?.text == "n2" && !atTop)
    let down = s.flip(1)
    #expect(down && s.current?.text == "n1" && s.position == "2 of 3")
    let (last, past) = (s.flip(1), s.flip(1))
    #expect(last && !past && s.current?.text == "n0")
  }

  @Test func renameReplacesTheFirstLineOnly() {
    var s = NotesStore()
    s.setText("\nOld title\nbody\nmore", now: t0)
    let id = s.currentID!
    s.rename(id, to: "New\ntitle ", now: t(1))
    #expect(s.current?.text == "\nNew title\nbody\nmore" && s.current?.edited == t(1))
    s.rename(id, to: "   ", now: t(2))
    #expect(s.current?.edited == t(1))                    // a blank name changes nothing
    let e = s.add(now: t(3)); s.rename(e, to: "Empty", now: t(4))
    #expect(s.current?.text == "Empty")
  }

  @Test func deleteMovesToTheNeighbourAndUndoBringsItBack() {
    var s = NotesStore()
    for i in 0..<3 { s.add(now: t(Double(i))); s.setText("n\(i)", now: t(Double(i))) }   // n2, n1, n0
    s.flip(1)
    let mid = s.currentID!
    s.delete(mid, now: t(10))
    #expect(s.notes.map(\.text) == ["n2", "n0"] && s.current?.text == "n0")
    #expect(s.canUndo(now: t(10 + NotesStore.undoSeconds)))
    let undone = s.undoDelete(now: t(12))
    #expect(undone && s.notes.map(\.text) == ["n2", "n1", "n0"] && s.currentID == mid && s.deleted == nil)
    let again = s.undoDelete(now: t(12))
    #expect(!again)                                       // only once

    s.delete(mid, now: t(20))
    let late = s.undoDelete(now: t(20 + NotesStore.undoSeconds + 0.1))
    #expect(!late)                                        // too late
    #expect(s.notes.count == 2 && s.deleted == nil)

    s.delete(s.notes[1].id, now: t(30))                  // the last one: current moves up
    #expect(s.current?.text == "n2")
    s.delete(s.notes[0].id, now: t(31))
    #expect(s.notes.isEmpty && s.currentID == nil && s.position == nil)
    let lastBack = s.undoDelete(now: t(32))
    #expect(lastBack && s.current?.text == "n2")
  }

  @Test func deletingABlankNoteLeavesNothingToUndo() {
    var s = NotesStore()
    s.setText("keep", now: t0)
    let b = s.add(now: t(1))
    s.delete(b, now: t(2))
    #expect(s.deleted == nil && !s.canUndo(now: t(2)) && s.current?.text == "keep")
  }

  @Test func deleteAll() {
    var s = NotesStore()
    s.setText("a", now: t0); s.add(now: t(1)); s.setText("b", now: t(1))
    s.delete(s.currentID!, now: t(2))
    s.deleteAll()
    let undo = s.undoDelete(now: t(3))
    #expect(s.notes.isEmpty && s.currentID == nil && !undo)
  }

  @Test func persistenceRoundTripKeepsOrderAndCurrentButNotUndo() throws {
    var s = NotesStore()
    s.setText("a", now: t0); s.add(now: t(1)); s.setText("b\nline 2", now: t(1)); s.add(now: t(2)); s.setText("c", now: t(2))
    s.flip(1)
    s.delete(s.notes[2].id, now: t(3))
    let back = try #require(NotesStore.decode(try s.encoded()))
    #expect(back.notes == s.notes && back.currentID == s.currentID && back.deleted == nil)
    #expect(NotesStore.decode(Data("not json".utf8)) == nil)
    #expect(NotesStore.decode(Data(#"{"version":1}"#.utf8)) == nil)
    // A saved current id that no longer exists falls back to the newest note.
    let orphan = #"{"version":1,"current":"\#(UUID().uuidString)","notes":[{"id":"\#(UUID().uuidString)","text":"x","created":"2026-11-29T10:00:00Z","edited":"2026-11-29T10:00:00Z"}]}"#
    #expect(NotesStore.decode(Data(orphan.utf8))?.current?.text == "x")
  }

  @Test func migratesTheSingleNote() {
    let m = NotesStore.migrated(legacy: "Call Sam\nBuy milk", date: t0)
    #expect(m.notes.count == 1 && m.current?.text == "Call Sam\nBuy milk" && m.current?.title == "Call Sam")
    #expect(m.current?.created == t0 && m.current?.edited == t0)
    #expect(NotesStore.migrated(legacy: "", date: t0).notes.isEmpty)
    #expect(NotesStore.migrated(legacy: String(repeating: "y", count: 30_000), date: t0).current?.text.count == NotesStore.limit)
  }

  @Test func exportNamesAreSafeAndUnique() {
    var s = NotesStore()
    for (i, text) in ["../etc/passwd", "Plan", "plan", "  ", "a:b\\c"].enumerated() {
      s.add(now: t(Double(i))); s.setText(text, now: t(Double(i)))
    }
    // The blank "  " note is reused by the next add, so 4 notes; newest first, so "plan" keeps the plain name.
    #expect(Set(s.exportNames) == ["-etc-passwd.txt", "Plan 2.txt", "plan.txt", "a-b-c.txt"])
    #expect(s.exportNames.allSatisfy { !$0.contains("/") && !$0.hasPrefix(".") })
  }
}
