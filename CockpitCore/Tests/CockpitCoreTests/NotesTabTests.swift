@testable import CockpitCore
import Dependencies
import DependenciesTestSupport
import Foundation
import Testing

@Suite(.serialized, .dependencies {
  try $0.bootstrapDatabase()
  $0.uuid = .incrementing
  $0.date.now = .distantPast
})
@MainActor
struct NotesTabTests {
  @Dependency(\.defaultDatabase) var database

  private func seedPiece() async throws -> UUID {
    let id = UUID()
    try await database.write { db in
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(
          id: id, kind: .article, title: "Piece", publisher: "Publisher", createdAt: .distantPast))
      }.execute(db)
    }
    return id
  }

  private func addNote(_ id: UUID, passage: String? = "Passage", words: String? = "Words",
    source: NoteSource) async throws {
    try await database.write { db in
      try NoteOperations.add(NoteText(passage: passage, words: words)!, source: source, id: id,
        at: .distantPast, in: db)
    }
  }

  @Test func selectingANoteWhosePieceIsHeldOpensThePiece() async throws {
    let pieceID = try await seedPiece(), noteID = UUID()
    try await database.write { db in
      try NoteOperations.add(NoteText(passage: "P", words: nil)!,
        source: .init(contentPieceID: pieceID, title: "T"), id: noteID, at: .distantPast, in: db)
    }
    let model = NotesTabModel()
    await model.select(noteID)
    #expect(model.detail == .piece(pieceID))
    #expect(model.preferredCompactColumn == .detail)
  }

  @Test func aLinkedNoteStillOpensItsPieceAndItsLinkOpensPrivately() async throws {
    let pieceID = try await seedPiece(), noteID = UUID()
    try await database.write { db in
      try NoteOperations.add(NoteText(passage: "Place", words: nil)!,
        source: .init(contentPieceID: pieceID, url: "https://example.com/page", excludesPassageFromExport: true),
        linkURL: "https://example.com/place", id: noteID, at: .distantPast, in: db)
    }
    let model = NotesTabModel()
    await model.select(noteID)
    #expect(model.detail == .piece(pieceID))
    let note = try #require(try await database.read { db in try Note.find(noteID).fetchOne(db) })
    #expect(note.linkURL == "https://example.com/place")
    model.openLinkTapped(note)
    #expect(model.browser?.startURL == URL(string: "https://example.com/place"))
    #expect(model.browser?.excludesPassageFromExport == true)
  }

  @Test func aNoteWhosePieceIsNotHeldOrNeverHadOneShowsItself() async throws {
    let missing = UUID(), orphan = UUID(), standalone = UUID()
    try await addNote(orphan, source: .init(contentPieceID: missing, title: "Gone"))
    try await addNote(standalone, source: .init(title: "Page", url: "https://example.org/a"))
    let model = NotesTabModel()
    await model.select(orphan)
    guard case let .note(first)? = model.detail else { Issue.record("expected note"); return }
    #expect(first.id == orphan)
    await model.select(standalone)
    guard case let .note(second)? = model.detail else { Issue.record("expected note"); return }
    #expect(second.sourceURL == "https://example.org/a")
  }

  @Test func deletingTheSelectedNoteClearsSelectionButASearchDoesNot() async throws {
    let id = UUID(), other = UUID()
    try await addNote(id, words: "alpha", source: .init(title: "A"))
    try await addNote(other, words: "beta", source: .init(title: "B"))
    let model = NotesTabModel()
    await model.select(id)
    model.notes.search = "beta"
    await model.notes.searchChanged()
    #expect(model.notes.content.notes.map(\.id) == [other])
    #expect(model.selection == id)
    #expect(model.detail != nil)
    await model.delete(other)
    #expect(model.selection == id)
    await model.delete(id)
    #expect(model.selection == nil)
    #expect(model.detail == nil)
    #expect(model.preferredCompactColumn == .sidebar)
  }

  @Test func browseOpensEmptyAndOpenPageCarriesTheExportFlag() throws {
    let model = NotesTabModel()
    model.browseButtonTapped()
    #expect(model.browser?.startURL == nil)
    #expect(model.browser?.excludesPassageFromExport == false)

    let withheld = Note(id: UUID(), text: NoteText(passage: "P", words: nil)!,
      source: .init(title: "T", url: "https://example.org/p", excludesPassageFromExport: true),
      findID: nil, at: .distantPast)
    model.openPageTapped(withheld)
    #expect(model.browser?.startURL == URL(string: "https://example.org/p"))
    #expect(model.browser?.excludesPassageFromExport == true)

    let local = Note(id: UUID(), text: NoteText(passage: "P", words: nil)!,
      source: .init(title: "T", url: "file:///private"), findID: nil, at: .distantPast)
    model.browser = nil
    model.openPageTapped(local)
    #expect(model.browser == nil)
  }

  @Test func keepingAFindWithNoPassageMakesAConfirmedFindAndNoNote() async throws {
    let pieceID = try await seedPiece()
    let notes = NotesModel()
    let kept = await notes.keepFind(name: "Soap", kind: "product", passage: nil,
      source: .init(contentPieceID: pieceID, title: "T"))
    #expect(kept)
    try await database.read { db in
      let finds = try PendingFind.all.fetchAll(db)
      #expect(finds.count == 1)
      #expect(finds.first?.state == .confirmed)
      #expect(finds.first?.name == "Soap")
      #expect(try Note.all.fetchAll(db).isEmpty)
    }
  }

  @Test func editsShowAndDeletionsMadeElsewhereClearTheSelection() async throws {
    let id = UUID()
    try await addNote(id, words: "before", source: .init(title: "A"))
    let model = NotesTabModel()
    await model.select(id)
    await model.notes.edit(id, words: "after")
    await model.refreshSelection()
    guard case let .note(edited)? = model.detail else { Issue.record("expected note"); return }
    #expect(edited.words == "after")
    // The Reader's own sheet deletes through its own NotesModel, not the tab's.
    await NotesModel().delete(id)
    await model.refreshSelection()
    #expect(model.selection == nil)
    #expect(model.detail == nil)
  }
}
