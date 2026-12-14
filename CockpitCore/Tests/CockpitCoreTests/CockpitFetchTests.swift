@testable import CockpitCore
import Foundation
import GRDB
import SQLiteData
import Synchronization
import Testing

struct CockpitFetchTests {
  @Test("Every fetch request declares the tables selected by its query")
  func declaredTablesCoverSelectedRegions() throws {
    let path = FileManager.default.temporaryDirectory
      .appendingPathComponent("cockpit-fetch-regions-\(UUID().uuidString).sqlite").path
    defer {
      try? FileManager.default.removeItem(atPath: path)
      try? FileManager.default.removeItem(atPath: path + "-wal")
      try? FileManager.default.removeItem(atPath: path + "-shm")
    }
    let database = try DatabaseQueue(path: path)
    try CockpitMigrations.makeMigrator().migrate(database)
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let pieceID = UUID()
    let streamID = UUID()
    let editionID = UUID()
    try database.write { db in
      try Stream.insert {
        Stream.Draft(Stream(
          id: streamID, name: "Mail", publisher: "Publisher", transport: .gmail,
          locator: "publisher@example.com"))
      }.execute(db)
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(
          id: pieceID, kind: .email, title: "A received message", creator: "Publisher",
          publisher: "Publisher", emailTreatment: .newsletter, createdAt: now))
      }.execute(db)
      try Artifact.insert {
        Artifact.Draft(Artifact(
          id: UUID(), streamID: streamID, transport: .gmail, providerID: "gmail:test-message",
          acquiredAt: now, providerProvenance: "{}", contentPieceID: pieceID))
      }.execute(db)
      try Edition.insert {
        Edition.Draft(Edition(id: editionID, date: now, state: .open))
      }.execute(db)
      try EditionEntry.insert {
        EditionEntry.Draft(EditionEntry(
          id: UUID(), editionID: editionID, contentPieceID: pieceID, section: .forYou,
          rank: 0, firstAdmittedEditionID: editionID))
      }.execute(db)
      try PendingFind.insert {
        PendingFind.Draft(PendingFind(
          id: UUID(), contentPieceID: pieceID, kind: "restaurant", name: "A place",
          descriptor: "A nearby place", rationale: "Mentioned in the message"))
      }.execute(db)
      try LaterMembership.insert {
        LaterMembership.Draft(LaterMembership(contentPieceID: pieceID, addedAt: now))
      }.execute(db)
      try LibraryMembership.insert {
        LibraryMembership.Draft(LibraryMembership(contentPieceID: pieceID, addedAt: now, admittedBy: "explicit"))
      }.execute(db)
    }

    let requests: [(String, any CockpitFetchKeyRequest)] = [
      ("ContentPieceListRequest", ContentPieceListRequest()),
      ("ContentPieceReaderRequest", ContentPieceReaderRequest(contentPieceID: UUID())),
      ("CurrentEditionRequest", CurrentEditionRequest()),
      ("FollowingRequest", FollowingRequest()),
      ("MatchedPersonalKnowledgeClaimRequest", MatchedPersonalKnowledgeClaimRequest(claimID: nil)),
      ("OfferReviewRequest", OfferReviewRequest(heroLimit: 4)),
      ("PendingFindForContentPieceRequest", PendingFindForContentPieceRequest(contentPieceID: UUID())),
      ("PendingFindListRequest", PendingFindListRequest()),
      ("PersonalKnowledgeHypothesisRequest", PersonalKnowledgeHypothesisRequest()),
      ("PersonalKnowledgeRequest", PersonalKnowledgeRequest()),
      ("ReaderTeachingClaimRequest", ReaderTeachingClaimRequest(contentPieceID: UUID())),
      ("RecentTrashRequest", RecentTrashRequest()),
      ("StreamHandlingRequest", StreamHandlingRequest(streamID: UUID())),
      ("TodayReadingQueueRequest", TodayReadingQueueRequest()),
      ("TodayRequest", TodayRequest()),
      ("TransactionalCorrectionRequest", TransactionalCorrectionRequest()),
      ("DailyLinkRequest", DailyLinkRequest()),
      ("GmailDispositionPolicyRequest", GmailDispositionPolicyRequest()),
      ("ListedFeedsRequest", ListedFeedsRequest(now: Date())),
    ]
    let tableNames = [
      "artifacts", "contentPieces", "contentRoleRoutingRules", "dailyLinks", "editionEntries", "editions",
      "emailSenderTreatmentOverrides", "emailTreatmentDetails", "gmailDispositionLogEntries",
      "gmailDispositionPolicies", "gmailSeriesDispositions", "gmailSyncStates", "interestAreas",
      "laterMemberships", "libraryMemberships", "listedPieceStates", "localAvailabilities",
      "localNormalizedTexts", "pendingFinds", "personalKnowledgeClaims", "personalKnowledgeTeachings",
      "streamPollStates", "streams", "todayAttentions",
    ]

    try database.read { db in
      for (name, request) in requests {
        let statements = Mutex<[String]>([])
        db.trace(options: .statement) { event in
          guard case let .statement(statement) = event else { return }
          statements.withLock { $0.append(statement.sql.lowercased()) }
        }
        _ = try request.fetch(db)
        db.trace(options: [], nil)
        let actualTables = tableNames.filter { table in
          statements.withLock { sql in sql.contains("\"\(table)\"") }
        }
        let declared = type(of: request).observedTables.map { $0.lowercased() }
        let missing = actualTables.filter { !declared.contains($0) }
        #expect(missing.isEmpty, "\(name) reads \(missing) but declares \(declared)")
      }
    }
  }
}
