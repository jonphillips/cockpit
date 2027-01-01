@testable import CockpitCore
import Dependencies
import DependenciesTestSupport
import Foundation
import SQLiteData
import Testing

@Suite(.serialized, .dependencies {
  try $0.bootstrapDatabase()
  $0.uuid = .incrementing
  $0.date.now = .distantPast
})
struct NotesTests {
  @Dependency(\.defaultDatabase) var database

  @Test func noteFormsAndPrivacy() throws {
    #expect(NoteText(passage: nil, words: " \n") == nil)
    #expect(NoteText(passage: " passage ", words: nil)?.passage == "passage")
    #expect(NoteText(passage: nil, words: " words ")?.words == "words")
    #expect(NoteText(passage: "passage", words: "words") != nil)
    let id = UUID()
    for treatment in EmailTreatment.allCases.map(Optional.some) + [nil] {
      let row = ContentPieceReaderRequest.Row(
        base: .init(id: id, kind: .email, title: "Fixture", creator: nil, publisher: "Example",
          publishedAt: nil, createdAt: .distantPast, summary: nil, canonicalURL: nil,
          isSubstantivePrimary: nil, bodyCompleteness: nil, emailTreatment: treatment,
          localNormalizedText: nil, localAvailabilityMode: nil, offlineExpiresAt: nil,
          laterAddedAt: nil, libraryAddedAt: nil),
        rawSourceText: nil, receivedAt: .distantPast, isUnread: false, mayBePrivatePage: false)
      #expect(NoteSource(row: row).excludesPassageFromExport ==
        (treatment == nil || treatment == .personal || treatment == .transactional))
    }
    let article = ContentPieceReaderRequest.Row(
      base: .init(id: id, kind: .article, title: "Fixture", creator: nil, publisher: "Example",
        publishedAt: nil, createdAt: .distantPast, summary: nil, canonicalURL: nil,
        isSubstantivePrimary: nil, bodyCompleteness: nil, emailTreatment: nil,
        localNormalizedText: nil, localAvailabilityMode: nil, offlineExpiresAt: nil,
        laterAddedAt: nil, libraryAddedAt: nil),
      rawSourceText: nil, receivedAt: .distantPast, isUnread: false, mayBePrivatePage: false)
    #expect(!NoteSource(row: article).excludesPassageFromExport)
  }

  @Test func selectionDecoderKeepsOnlyDistinctWebLinksInOrder() {
    let selection = PageSelectionScript.decode([
      "text": "148 Noble Street",
      "links": ["mailto:jon@example.com", "https://example.com/a", "javascript:alert(1)",
        "https://example.com/a", "http://example.org/b"],
    ])
    #expect(selection.text == "148 Noble Street")
    #expect(selection.links.map(\.absoluteString) == ["https://example.com/a", "http://example.org/b"])
  }

  @Test func notesPersistOptionalLinkURL() async throws {
    let noLink = UUID(), linked = UUID()
    try await database.write { db in
      try NoteOperations.add(NoteText(passage: "line", words: nil)!, id: noLink, at: .distantPast, in: db)
      try NoteOperations.add(NoteText(passage: "line", words: nil)!, linkURL: "https://example.com/item",
        id: linked, at: .distantPast, in: db)
      #expect(try Note.find(noLink).fetchOne(db)?.linkURL == nil)
      #expect(try Note.find(linked).fetchOne(db)?.linkURL == "https://example.com/item")
    }
  }

  @Test func appendedLinkMigrationKeepsExistingNotes() throws {
    let database = try SQLiteData.defaultDatabase()
    let migrator = CockpitMigrations.makeMigrator()
    try migrator.migrate(database, upTo: "Sync notes and admit their pieces")
    let noteID = UUID()
    try database.write { db in
      try #sql("""
        INSERT INTO notes (id, passage, words, excludesPassageFromExport, createdAt, updatedAt)
        VALUES (\(bind: noteID), 'Old line', NULL, 0, '2026-01-01 00:00:00', '2026-01-01 00:00:00')
        """).execute(db)
    }
    try migrator.migrate(database)
    try database.read { db in
      let note = try #require(try Note.find(noteID).fetchOne(db))
      #expect(note.passage == "Old line")
      #expect(note.linkURL == nil)
    }
  }

  @Test func keepFindAddsMissingLinkToExistingFindButNeverReplacesOne() async throws {
    let pieceID = UUID()
    try await database.write { db in
      try ContentPiece.insert { ContentPiece.Draft(id: pieceID, kind: .article, title: "Fixture",
        publisher: "Example", createdAt: .distantPast) }.execute(db)
      let id = PendingFindOperations.id(kind: "place", name: "Noble Street", sourceURL: nil, for: pieceID)
      try PendingFind.insert { PendingFind.Draft(PendingFind(id: id, contentPieceID: pieceID, kind: "place",
        name: "Noble Street", descriptor: "", rationale: "", sourceURL: "https://example.com/newsletter?utm_source=mail#intro")) }.execute(db)
      let source = NoteSource(contentPieceID: pieceID, url: "https://example.com/newsletter#details")
      _ = try NoteOperations.keepFind(name: "Noble Street", kind: "place", passage: "Noble Street",
        source: source, linkURL: "https://example.com/newsletter#selected", noteID: UUID(), at: .distantPast, in: db)
      _ = try NoteOperations.keepFind(name: "Noble Street", kind: "place", passage: "Noble Street",
        source: source, linkURL: "https://example.com/newsletter#other", noteID: UUID(), at: .distantPast, in: db)
      #expect(try PendingFind.fetchCount(db) == 1)
      #expect(try PendingFind.find(id).fetchOne(db)?.sourceURL == "https://example.com/newsletter#selected")
      try PendingFind.find(id).update { $0.sourceURL = #bind(source.url) }.execute(db)
      _ = try NoteOperations.keepFind(name: "Noble Street", kind: "place", passage: "Noble Street",
        source: source, linkURL: "https://example.com/newsletter#restored", noteID: UUID(), at: .distantPast, in: db)
      #expect(try PendingFind.find(id).fetchOne(db)?.sourceURL == "https://example.com/newsletter#restored")
    }
  }

  @Test func noteSurvivesMissingPieceAndSharesRetainedPiece() async throws {
    let device = try HuntDevice()
    try await device.launch()
    try await device.seedFeedPiece(1)
    let id = piece(1)
    let noteID = UUID()
    try await device.database.write { db in
      try NoteOperations.add(NoteText(passage: "Selected", words: "Mine")!,
        source: .init(contentPieceID: id, title: "Fixture"), id: noteID, at: .distantPast, in: db)
      #expect(try SharedContentPiece.find(id).fetchOne(db) != nil)
    }
    try await device.sync()
    #expect(device.hasCloudRecord(noteID, "notes"))
    #expect(device.hasCloudRecord(id, "sharedContentPieces"))
    try await device.database.write { db in
      try ContentPiece.find(id).delete().execute(db)
      #expect(try Note.find(noteID).fetchOne(db)?.passage == "Selected")
    }
  }

  @Test func savesEveryNoteFormAndPrivacyFlag() async throws {
    try await database.write { db in
      for (passage, words) in [("Passage" as String?, nil as String?), (nil, "Words"), ("Passage", "Words")] {
        let text = try #require(NoteText(passage: passage, words: words))
        let id = UUID()
        try NoteOperations.add(text, source: .init(excludesPassageFromExport: true), id: id, at: .distantPast, in: db)
        let saved = try #require(try Note.find(id).fetchOne(db))
        #expect(saved.passage == passage)
        #expect(saved.words == words)
        #expect(saved.excludesPassageFromExport)
      }
    }
  }

  @Test func reusesExtractedFindWithDifferentSourceURL() async throws {
    let pieceID = UUID(), existingID = UUID()
    try await database.write { db in
      try ContentPiece.insert { ContentPiece.Draft(id: pieceID, kind: .article, title: "Fixture",
        publisher: "Example", createdAt: .distantPast) }.execute(db)
      try PendingFind.insert { PendingFind.Draft(PendingFind(id: existingID, contentPieceID: pieceID,
        kind: "product", name: "Soap", descriptor: "Citrus", rationale: "")) }.execute(db)
      try NoteOperations.keepFind(name: "Soap", kind: "product", passage: "Soap",
        source: .init(contentPieceID: pieceID, url: "https://example.com/newsletter"),
        noteID: UUID(), at: .distantPast, in: db)
      #expect(try PendingFind.all.fetchAll(db).count == 1)
      #expect(try PendingFind.find(existingID).fetchOne(db)?.state == .confirmed)
      #expect(try Note.all.fetchAll(db).first?.findID == existingID)
    }
  }

  /// The Find may share the derived ID (same source URL) or not.
  @Test(arguments: ["https://example.com/newsletter", nil] as [String?])
  func keepingADismissedFindRestoresIt(extractedURL: String?) async throws {
    let pieceID = UUID()
    let source = NoteSource(contentPieceID: pieceID, url: "https://example.com/newsletter")
    let existingID = PendingFindOperations.id(kind: "product", name: "Soap", sourceURL: extractedURL, for: pieceID)
    try await database.write { db in
      try ContentPiece.insert { ContentPiece.Draft(id: pieceID, kind: .article, title: "Fixture",
        publisher: "Example", createdAt: .distantPast) }.execute(db)
      try PendingFind.insert { PendingFind.Draft(PendingFind(id: existingID, contentPieceID: pieceID,
        kind: "product", name: "Soap", descriptor: "Citrus", rationale: "", sourceURL: extractedURL,
        state: .dismissed)) }.execute(db)
      try NoteOperations.keepFind(name: "Soap", kind: "product", passage: "Soap", source: source,
        noteID: UUID(), at: .distantPast, in: db)
      let finds = try PendingFind.all.fetchAll(db)
      #expect(finds.map(\.id) == [existingID])
      #expect(finds.first?.state == .confirmed)
      #expect(try Note.all.fetchAll(db).first?.findID == existingID)
    }
  }

  @Test func keepingOneOfTwoMatchingFindsAddsNoThird() async throws {
    let pieceID = UUID()
    try await database.write { db in
      try ContentPiece.insert { ContentPiece.Draft(id: pieceID, kind: .article, title: "Fixture",
        publisher: "Example", createdAt: .distantPast) }.execute(db)
      for url in ["https://example.com/a", "https://example.com/b"] {
        try PendingFind.insert { PendingFind.Draft(PendingFind(
          id: PendingFindOperations.id(kind: "product", name: "Soap", sourceURL: url, for: pieceID),
          contentPieceID: pieceID, kind: "product", name: "Soap", descriptor: "Citrus", rationale: "",
          sourceURL: url)) }.execute(db)
      }
      try NoteOperations.keepFind(name: "Soap", kind: "product", passage: "Soap",
        source: .init(contentPieceID: pieceID), noteID: UUID(), at: .distantPast, in: db)
      let finds = try PendingFind.all.fetchAll(db)
      #expect(finds.count == 2)
      let kept = finds.filter { $0.state == .confirmed }
      #expect(kept.count == 1)
      #expect(try Note.all.fetchAll(db).first?.findID == kept.first?.id)
    }
  }

  @Test func keepAndRecomposePreservesNoteAndFindState() async throws {
    let pieceID = UUID(), noteID = UUID()
    try await database.write { db in
      try ContentPiece.insert { ContentPiece.Draft(id: pieceID, kind: .article,
        title: "Fixture", publisher: "Example", createdAt: .distantPast) }.execute(db)
      let source = NoteSource(contentPieceID: pieceID, title: "Fixture", url: "https://example.com/a")
      try NoteOperations.keepFind(name: "Sample", kind: "product", passage: "Selected",
        source: source, noteID: noteID, at: .distantPast, in: db)
      let id = PendingFindOperations.id(kind: "product", name: "Sample", sourceURL: source.url, for: pieceID)
      let proposal = JudgmentFind(kind: "product", name: "Sample", descriptor: "Updated",
        rationale: "Reason", sourceURL: source.url, hints: [:])
      try PendingFindOperations.persist([proposal], for: pieceID, in: db)
      #expect(try PendingFind.find(id).fetchOne(db)?.state == .confirmed)
      #expect(try Note.find(noteID).fetchOne(db)?.passage == "Selected")
      #expect(try Note.find(noteID).fetchOne(db)?.findID == id)
    }
  }

  @Test @MainActor func teachingReasonRemainsSeparate() async throws {
    let id = UUID(), teaching = UUID()
    try await database.write { db in
      try ContentPiece.insert { ContentPiece.Draft(id: id, kind: .article, title: "Fixture",
        publisher: "Example", createdAt: .distantPast) }.execute(db)
    }
    let model = NotesModel(pieceID: id)
    #expect(await model.beginTeaching(passage: "Quoted passage", source: .init(contentPieceID: id)))
    try await database.write { db in
      #expect(try Note.all.fetchAll(db).contains { $0.passage == "Quoted passage" && $0.words == nil })
      let proposal = PersonalKnowledgeProposal(id: UUID(), kind: .interest,
        claim: "I value examples", scope: "", action: .newClaim, requiresConfirmation: true, rationale: "Reason")
      try PersonalKnowledgeOperations.applyReaderTeaching(proposal, reason: "My reason",
        contentPieceID: id, teachingID: teaching, claimID: UUID(), at: .distantPast, in: db)
      #expect(try PersonalKnowledgeTeaching.find(teaching).fetchOne(db)?.reason == "My reason")
    }
  }
}
