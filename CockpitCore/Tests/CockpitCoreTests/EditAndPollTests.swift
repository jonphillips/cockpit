@testable import CockpitCore
import Dependencies
import DependenciesTestSupport
import Foundation
import SQLiteData
import Testing

@Suite(.serialized, .dependencies {
  $0.uuid = .incrementing
  try $0.bootstrapDatabase()
})
@MainActor
struct EditAndPollTests {
  @Dependency(\.defaultDatabase) private var database
  private let id = UUID(81_001)
  private let date = Date(timeIntervalSince1970: 1_700_000_000)

  @Test func correctionsSurviveClassificationAndGmailReread() async throws {
    let message = HuntDevice.message("correction")
    try await database.write { db in
      let piece = try GmailInboxIngestor.record(
        message: message, artifactID: UUID(81_002), accountID: "account",
        acquiredAt: date, namespace: ContentIdentity.cockpitNamespace, in: db)
      try EditionOperations.correctIsSubstantivePrimary(for: piece.id, to: true, in: db)
      try EditionOperations.applyClassification(.init(
        contentPieceID: piece.id, admit: false, isSubstantivePrimary: false, section: nil,
        rank: nil, rationale: nil, subjects: ["topic"], summary: "New summary",
        bodyCompleteness: .full, finds: nil), in: db)
      let reread = try GmailInboxIngestor.record(
        message: message, artifactID: UUID(81_003), accountID: "account",
        acquiredAt: date, namespace: ContentIdentity.cockpitNamespace, in: db)
      #expect(reread.isSubstantivePrimary == true)
      #expect(reread.isSubstantivePrimaryCorrected)
      #expect(reread.summary == "New summary")
    }
  }

  @Test func readerCorrectionAndUncorrectedClassification() async throws {
    try await database.write { db in
      for pieceID in [id, UUID(81_004)] {
        try ContentPiece.insert {
          ContentPiece.Draft(ContentPiece(
            id: pieceID, kind: .article, title: "Story", publisher: "Publisher", createdAt: date))
        }.execute(db)
      }
    }
    let model = ContentPieceReaderModel(contentPieceID: id)
    await model.correctIsSubstantivePrimary(to: true)
    try await database.write { db in
      for pieceID in [id, UUID(81_004)] {
        try EditionOperations.applyClassification(.init(
          contentPieceID: pieceID, admit: false, isSubstantivePrimary: false, section: nil,
          rank: nil, rationale: nil, subjects: nil, summary: "Summary", finds: nil), in: db)
      }
      let corrected = try #require(try ContentPiece.find(id).fetchOne(db))
      let ordinary = try #require(try ContentPiece.find(UUID(81_004)).fetchOne(db))
      #expect(corrected.isSubstantivePrimary == true && corrected.isSubstantivePrimaryCorrected)
      #expect(ordinary.isSubstantivePrimary == false && !ordinary.isSubstantivePrimaryCorrected)
    }
  }

  @Test func editingOnlyWritesChangedFields() async throws {
    let streamID = UUID(81_005)
    let draft = StreamDraft(id: streamID, name: "Feed", publisher: "Publisher",
      locator: "https://example.com/feed", interestAreaName: "General", isGrabBag: true)
    try await database.write { db in
      var new = draft
      new.id = nil
      try StreamOperations.save(new, streamID: streamID, interestAreaID: UUID(81_006), in: db)
      try Stream.find(streamID).update { $0.isEssential = true }.execute(db)
      try #sql("CREATE TABLE editAudit (field TEXT)").execute(db)
      try #sql("""
        CREATE TRIGGER auditOtherStream AFTER UPDATE OF publisher, interestAreaID, transport, locator,
          handling, handlingGuidance, isEssential, isGrabBag ON streams
        BEGIN INSERT INTO editAudit VALUES ('other'); END
        """).execute(db)
      try #sql("""
        CREATE TRIGGER auditAnyStream AFTER UPDATE ON streams
        BEGIN INSERT INTO editAudit VALUES ('update'); END
        """).execute(db)
      try #sql("""
        CREATE TRIGGER auditName AFTER UPDATE OF name ON streams
        BEGIN INSERT INTO editAudit VALUES ('name'); END
        """).execute(db)
      try StreamOperations.save(draft, original: draft, streamID: streamID, interestAreaID: UUID(81_006), in: db)
      #expect(try String.fetchAll(db, sql: "SELECT field FROM editAudit").isEmpty)
      var edited = draft
      edited.name = "Renamed"
      try StreamOperations.save(edited, original: draft, streamID: streamID, interestAreaID: UUID(81_006), in: db)
      let fields = try String.fetchAll(db, sql: "SELECT field FROM editAudit")
      #expect(fields.sorted() == ["name", "update"])
      #expect(try Stream.find(streamID).fetchOne(db)?.isEssential == true)
      edited.interestAreaName = "New area"
      try StreamOperations.save(edited, original: draft, streamID: streamID, interestAreaID: UUID(81_007), in: db)
      #expect(try Stream.find(streamID).fetchOne(db)?.interestAreaID == UUID(81_007))
    }
  }

  @Test func staleEssentialEditRespectsCurrentListedHandling() async throws {
    let streamID = UUID(81_010)
    let original = StreamDraft(id: streamID, name: "Feed", publisher: "Publisher",
      locator: "https://example.com/feed")
    try await database.write { db in
      var new = original
      new.id = nil
      try StreamOperations.save(new, streamID: streamID, interestAreaID: UUID(81_011), in: db)
      try Stream.find(streamID).update { $0.handling = #bind(StreamHandling.listed) }.execute(db)
      var edited = original
      edited.isEssential = true
      try StreamOperations.save(edited, original: original, streamID: streamID, interestAreaID: UUID(81_011), in: db)
      let saved = try #require(try Stream.find(streamID).fetchOne(db))
      #expect(saved.handling == .listed && !saved.isEssential)
    }
  }

  @Test func turningAnOpenFeedToListedClearsEssential() async throws {
    let streamID = UUID(81_030)
    let original = StreamDraft(id: streamID, name: "Feed", publisher: "Publisher",
      locator: "https://example.com/feed")
    try await database.write { db in
      var new = original
      new.id = nil
      try StreamOperations.save(new, streamID: streamID, interestAreaID: UUID(81_031), in: db)
      // Marked Essential after the editor opened, so the opening draft doesn't know.
      try Stream.find(streamID).update { $0.isEssential = true }.execute(db)
      var edited = original
      edited.handling = .listed
      try StreamOperations.save(edited, original: original, streamID: streamID, interestAreaID: UUID(81_031), in: db)
      let saved = try #require(try Stream.find(streamID).fetchOne(db))
      #expect(saved.handling == .listed && !saved.isEssential)
    }
  }

  @Test(arguments: ["2026-12-01T10:00:00.123456Z", "2026-12-01T10:00:00.9999999Z"])
  func pollingADateFinerThanStorageWritesNothing(_ published: String) async throws {
    let source = Stream(id: UUID(81_032), name: "Feed", publisher: "Publisher", transport: .atom,
      locator: "https://example.com/feed")
    try await database.write { db in try Stream.insert { Stream.Draft(source) }.execute(db) }
    func poll(_ published: String) async throws {
      let xml = """
        <feed xmlns="http://www.w3.org/2005/Atom"><title>Feed</title><entry><title>Story</title>
        <id>story</id><link href="https://example.com/story"/><published>\(published)</published>
        <summary>Body</summary></entry></feed>
        """
      let client = FeedClient { _ in Data(xml.utf8) }
      _ = try await FeedIngestor(client: client, now: { date }).ingest(stream: source, into: database)
    }
    try await poll(published)
    try await database.write { db in
      try #sql("CREATE TABLE dateAudit (field TEXT)").execute(db)
      try #sql("""
        CREATE TRIGGER auditDate AFTER UPDATE ON contentPieces
        BEGIN INSERT INTO dateAudit VALUES ('update'); END
        """).execute(db)
    }
    try await poll(published)
    #expect(try await database.read { try String.fetchAll($0, sql: "SELECT field FROM dateAudit") }.isEmpty)
    try await poll("2026-12-01T10:00:05Z")
    #expect(try await database.read { try String.fetchAll($0, sql: "SELECT field FROM dateAudit") } == ["update"])
  }

  @Test func feedWritesOnlyChangedSourceFieldsAndText() async throws {
    let source = Stream(id: UUID(81_008), name: "Feed", publisher: "Publisher", transport: .rss,
      locator: "https://example.com/feed")
    try await database.write { db in try Stream.insert { Stream.Draft(source) }.execute(db) }
    func poll(_ title: String, _ body: String) async throws -> ContentPiece {
      let xml = """
        <rss version="2.0"><channel><title>Feed</title><item><title>\(title)</title>
        <link>https://example.com/story</link><guid>story</guid><description>\(body)</description>
        </item></channel></rss>
        """
      let client = FeedClient { _ in Data(xml.utf8) }
      return try #require(try await FeedIngestor(client: client, now: { date })
        .ingest(stream: source, into: database).first)
    }
    let piece = try await poll("Original", "Body")
    try await database.write { db in
      try EditionOperations.correctIsSubstantivePrimary(for: piece.id, to: true, in: db)
      try #sql("CREATE TABLE pollAudit (field TEXT)").execute(db)
      try #sql("""
        CREATE TRIGGER auditStory AFTER UPDATE OF title ON contentPieces
        BEGIN INSERT INTO pollAudit VALUES ('title'); END
        """).execute(db)
      try #sql("""
        CREATE TRIGGER auditPrimary AFTER UPDATE OF kind, creator, publisher, publishedAt, canonicalURL,
          bodyCompleteness, isSubstantivePrimary, isSubstantivePrimaryCorrected, summary, subjects, createdAt
          ON contentPieces
        BEGIN INSERT INTO pollAudit VALUES ('primary'); END
        """).execute(db)
      try #sql("""
        CREATE TRIGGER auditText AFTER UPDATE ON localNormalizedTexts
        BEGIN INSERT INTO pollAudit VALUES ('text'); END
        """).execute(db)
    }
    _ = try await poll("Original", "Body")
    #expect(try await database.read { try String.fetchAll($0, sql: "SELECT field FROM pollAudit") }.isEmpty)
    let changed = try await poll("Changed", "Body")
    #expect(changed.title == "Changed")
    #expect(try await database.read { try String.fetchAll($0, sql: "SELECT field FROM pollAudit") } == ["title"])
    _ = try await poll("Changed", "New body")
    #expect(try await database.read { try NormalizedTextOperations.text(for: piece.id, in: $0) }?.contains("New body") == true)
    #expect(try await database.read { try ContentPiece.find(piece.id).fetchOne($0)?.isSubstantivePrimaryCorrected } == true)
  }
}
