@testable import CockpitCore
import Dependencies
import DependenciesTestSupport
import Foundation
import SQLiteData
import Testing

@Suite(.serialized, .dependencies { try $0.bootstrapDatabase() })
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
        rawSourceText: nil, receivedAt: .distantPast, isUnread: false)
      #expect(NoteSource(row: row).excludesPassageFromExport ==
        (treatment == nil || treatment == .personal || treatment == .transactional))
    }
    let article = ContentPieceReaderRequest.Row(
      base: .init(id: id, kind: .article, title: "Fixture", creator: nil, publisher: "Example",
        publishedAt: nil, createdAt: .distantPast, summary: nil, canonicalURL: nil,
        isSubstantivePrimary: nil, bodyCompleteness: nil, emailTreatment: nil,
        localNormalizedText: nil, localAvailabilityMode: nil, offlineExpiresAt: nil,
        laterAddedAt: nil, libraryAddedAt: nil),
      rawSourceText: nil, receivedAt: .distantPast, isUnread: false)
    #expect(!NoteSource(row: article).excludesPassageFromExport)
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

  @Test func teachingReasonRemainsSeparate() async throws {
    let id = UUID(), teaching = UUID()
    try await database.write { db in
      try ContentPiece.insert { ContentPiece.Draft(id: id, kind: .article, title: "Fixture",
        publisher: "Example", createdAt: .distantPast) }.execute(db)
      try NoteOperations.add(NoteText(passage: "Quoted passage", words: nil)!,
        source: .init(contentPieceID: id), id: UUID(), at: .distantPast, in: db)
      let proposal = PersonalKnowledgeProposal(id: UUID(), kind: .interest,
        claim: "I value examples", scope: "", action: .newClaim, requiresConfirmation: true, rationale: "Reason")
      try PersonalKnowledgeOperations.applyReaderTeaching(proposal, reason: "My reason",
        contentPieceID: id, teachingID: teaching, claimID: UUID(), at: .distantPast, in: db)
      #expect(try PersonalKnowledgeTeaching.find(teaching).fetchOne(db)?.reason == "My reason")
    }
  }
}
