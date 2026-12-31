@testable import CockpitCore
import Foundation
import GRDB
import DependenciesTestSupport
import SQLiteData
import Synchronization
import Testing

@Suite(.dependencies { $0.uuid = .incrementing })
struct ArtifactScreenReadTests {
  @Test("Live screen fetches do not select message bodies during a Gmail ingest write return")
  func observedFetchesAvoidBodiesDuringCommitReturn() async throws {
    let path = FileManager.default.temporaryDirectory
      .appendingPathComponent("cockpit-screen-read-\(UUID().uuidString).sqlite").path
    defer {
      try? FileManager.default.removeItem(atPath: path)
      try? FileManager.default.removeItem(atPath: path + "-wal")
      try? FileManager.default.removeItem(atPath: path + "-shm")
    }
    let inWriteReturn = Mutex(false)
    let statements = Mutex<[String]>([])
    let database = try DatabasePool(path: path)
    try CockpitMigrations.makeMigrator().migrate(database)
    let original = Self.message(id: "existing", subject: "Original subject", unread: false)
    let initialTime = Date(timeIntervalSince1970: 1_000)
    let initialReport = try await GmailInboxIngestor(
      client: GmailInboxClient(currentInbox: {
        GmailInboxSnapshot(accountID: "jon@example.com", historyID: "h1", messages: [original])
      }), now: { initialTime }
    ).ingest(into: database)
    let existingPieceID = try #require(initialReport.contentPieces.first?.id)
    let maybeArtifactID = try await database.read { db in
      try Artifact.where { $0.contentPieceID.eq(existingPieceID) }.fetchOne(db)?.id
    }
    let existingArtifactID = try #require(maybeArtifactID)
    let streamID = UUID()
    try await database.write { db in
      try Stream.insert {
        Stream.Draft(Stream(
          id: streamID, name: "Mail", publisher: "Publisher", transport: .gmail,
          locator: "letters.example.com"))
      }.execute(db)
      try Artifact.find(existingArtifactID).update { $0.streamID = #bind(streamID) }.execute(db)
    }

    let today = CockpitFetch(wrappedValue: TodayRequest.Value(), TodayRequest(), database: database)
    let readingQueue = CockpitFetch(
      wrappedValue: TodayReadingQueueRequest.Value(), TodayReadingQueueRequest(), database: database)
    let finds = CockpitFetch(
      wrappedValue: PendingFindListRequest.Value(), PendingFindListRequest(), database: database)
    let list = CockpitFetch(
      wrappedValue: ContentPieceListRequest.Value(), ContentPieceListRequest(), database: database)
    let streamHandling = CockpitFetch(
      wrappedValue: StreamHandlingRequest.Value(), StreamHandlingRequest(streamID: streamID), database: database)
    try await today.load()
    try await readingQueue.load()
    try await finds.load()
    try await list.load()
    try await streamHandling.load()
    try await database.write { db in
      db.trace(options: .statement) { event in
        guard case let .statement(statement) = event else { return }
        guard inWriteReturn.withLock({ $0 }) else { return }
        statements.withLock { $0.append(statement.sql) }
      }
    }
    statements.withLock { $0.removeAll() }

    let added = Self.message(id: "new", subject: "New subject", unread: true)
    let clockCalls = Mutex(0)
    let clock: @Sendable () -> Double = {
      let call = clockCalls.withLock { value -> Int in
        value += 1
        return value
      }
      if call == 3 { inWriteReturn.withLock { $0 = true } }
      if call == 4 { inWriteReturn.withLock { $0 = false } }
      return Double(call)
    }
    let client = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse },
      inboxChangeSet: { _, _, _ in
        GmailInboxChangeSet(
          accountID: "jon@example.com", historyID: "h2", pageCount: 1,
          changes: [GmailInboxChange(id: "existing", category: .primary),
            GmailInboxChange(id: "new", category: .primary)])
      },
      readMessage: { _, _ in added },
      readLabels: { id in GmailInboxLabels(isUnread: id == "existing") })
    let report = try await GmailInboxIngestor(
      client: client, now: { Date(timeIntervalSince1970: 2_000) }, writeClock: clock
    ).ingest(into: database)
    let addedPieceID = try #require(report.contentPieces.first?.id)
    // Hang safety only; the assertions below return as soon as the rows arrive.
    let deadline = ContinuousClock.now + .seconds(30)
    while ContinuousClock.now < deadline {
      if today.wrappedValue.rows.contains(where: { $0.id == addedPieceID }),
        readingQueue.wrappedValue.rows.contains(where: { $0.id == addedPieceID }),
        list.wrappedValue.rows.contains(where: { $0.id == addedPieceID }) { break }
      await Task.yield()
    }

    let commitStatements = statements.withLock { $0 }
    #expect(report.contentPieces.count == 1)
    #expect(today.wrappedValue.rows.contains { $0.id == addedPieceID })
    #expect(readingQueue.wrappedValue.rows.contains { $0.id == addedPieceID })
    #expect(list.wrappedValue.rows.contains { $0.id == addedPieceID })
    #expect(!commitStatements.contains {
      $0.localizedCaseInsensitiveContains("SELECT") && $0.localizedCaseInsensitiveContains("artifacts")
    })
    #expect(!commitStatements.contains {
      $0.localizedCaseInsensitiveContains("SELECT") && $0.localizedCaseInsensitiveContains("contentPieces")
    })
    #expect(!commitStatements.contains { $0.localizedCaseInsensitiveContains("rawSourceText") })
    let artifacts = try await database.read { db in
      try ArtifactScreenRead.fetchAll(db)
    }
    #expect(artifacts.count == 2)
    #expect(artifacts.first { $0.id == existingArtifactID }?.providerIsUnread == true)
    #expect(artifacts.contains {
      $0.providerID == GmailInboxIngestor.stableProviderID(accountID: "jon@example.com", messageID: "new")
    })
    withExtendedLifetime((today, readingQueue, finds, list, streamHandling)) {}
  }

  private static func message(id: String, subject: String, unread: Bool) -> GmailInboxMessage {
    GmailInboxMessage(
      id: id, threadID: "thread-\(id)", headers: [
        GmailInboxHeader(name: "From", value: "Publisher <letters@example.com>"),
        GmailInboxHeader(name: "Subject", value: subject),
        GmailInboxHeader(name: "List-ID", value: "Letters <letters.example.com>"),
        GmailInboxHeader(name: "Precedence", value: "bulk"),
      ], bodyHTML: "<p>\(subject) \(String(repeating: "body ", count: 12_500))</p>",
      labelIDs: unread ? ["INBOX", "UNREAD"] : ["INBOX"])
  }

  @Test("Screen artifact index is appended after the prior schema and covers the projection")
  func migrationAndCoveringPlan() throws {
    let database = try SQLiteData.defaultDatabase()
    let migrator = CockpitMigrations.makeMigrator()
    try migrator.migrate(database, upTo: "M6 S-l1 listed piece states")
    let pieceID = UUID()
    let artifactID = UUID()
    let streamID = UUID()
    try database.write { db in
      try #sql("""
        INSERT INTO "streams" ("id", "name", "publisher", "transport", "locator")
        VALUES (\(bind: streamID), 'Mail', 'Publisher', 'gmail', 'publisher@example.com')
        """).execute(db)
      try #sql("""
        INSERT INTO "contentPieces" ("id", "kind", "title", "publisher", "createdAt")
        VALUES (\(bind: pieceID), 'email', 'A message', 'Publisher', '2026-12-12 12:00:00')
        """).execute(db)
      try #sql("""
        INSERT INTO "artifacts"
          ("id", "streamID", "transport", "providerID", "canonicalURL", "acquiredAt", "rawSourceText", "contentPieceID")
        VALUES (\(bind: artifactID), \(bind: streamID), 'gmail', 'provider', NULL, '2026-12-12 12:00:00', 'large body', \(bind: pieceID))
        """).execute(db)
    }
    try migrator.migrate(database)

    try database.read { db in
      let rows = try ArtifactScreenRead.fetchAll(db)
      #expect(rows.count == 1)
      #expect(rows[0].id == artifactID)
      #expect(rows[0].providerID == "provider")
      #expect(rows[0].contentPieceID == pieceID)
    }
    try database.write { db in
      for index in 0..<100 {
        try #sql("""
          INSERT INTO "artifacts" ("id", "transport", "providerID", "acquiredAt")
          VALUES (\(bind: UUID()), 'gmail', \(bind: "other-\(index)"), '2026-12-12 12:00:00')
          """).execute(db)
      }
      try #sql("ANALYZE").execute(db)
    }

    try database.read { db in
      // Plan the SQL the app actually runs, not a hand-written copy of it.
      let traced = Mutex<[String]>([])
      db.trace(options: .statement) { event in
        guard case let .statement(statement) = event else { return }
        traced.withLock { $0.append(statement.expandedSQL) }
      }
      _ = try ArtifactScreenRead.fetchAll(db)
      _ = try RecentTrashRequest().fetch(db)
      _ = try StreamHandlingRequest(streamID: streamID).fetch(db)
      db.trace(options: [], nil)
      let artifactReads = traced.withLock { $0 }.filter { $0.contains("\"artifacts\"") }
      #expect(artifactReads.count == 3)
      let streamHandlingSQL = artifactReads.first { $0.contains("streamID") && $0.contains("WHERE") }
      #expect(streamHandlingSQL != nil, "\(artifactReads)")
      guard let streamHandlingSQL else { return }
      let streamDetails = try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN \(streamHandlingSQL)")
        .map { $0["detail"] as String }
      #expect(
        streamDetails.contains { $0.contains("USING COVERING INDEX index_artifacts_on_streamID_contentPieceID") },
        "\(streamHandlingSQL)\n\(streamDetails)")
      for sql in artifactReads where sql != streamHandlingSQL {
        let details = try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN \(sql)").map { $0["detail"] as String }
        if sql.contains("JOIN \"artifacts\"") {
          #expect(details.contains { $0.contains("artifacts USING INDEX index_artifacts_on_providerID") }, "\(sql)\n\(details)")
        } else {
          #expect(details.contains { $0.contains("artifacts USING COVERING INDEX index_artifacts_for_screen_reads") }, "\(sql)\n\(details)")
        }
      }
      let indexSQL = try #sql("""
        SELECT sql FROM sqlite_master
        WHERE type = 'index' AND name = 'index_artifacts_for_screen_reads'
        """, as: String.self).fetchOne(db)
      #expect(indexSQL?.contains("providerProvenance") == true)
      let streamIndex = try #sql("""
        SELECT sql FROM sqlite_master
        WHERE type = 'index' AND name = 'index_artifacts_on_streamID_contentPieceID'
        """, as: String.self).fetchOne(db)
      #expect(streamIndex?.contains("\"streamID\", \"contentPieceID\"") == true)

      let providerPlan = try Row.fetchAll(
        db, sql: "EXPLAIN QUERY PLAN SELECT \"id\", \"streamID\" FROM \"artifacts\" WHERE \"providerID\" = 'provider'")
        .map { $0["detail"] as String }
      #expect(providerPlan.contains { $0.contains("SEARCH artifacts USING INDEX index_artifacts_on_providerID") }, "\(providerPlan)")
      #expect(!providerPlan.contains { $0.contains("SCAN artifacts") }, "\(providerPlan)")

      let departedPlan = try Row.fetchAll(
        db, sql: "EXPLAIN QUERY PLAN SELECT \"contentPieceID\" FROM \"artifacts\" WHERE \"transport\" = 'gmail' AND \"providerID\" = 'provider'")
        .map { $0["detail"] as String }
      #expect(departedPlan.contains { $0.contains("SEARCH artifacts USING INDEX index_artifacts_on_providerID") }, "\(departedPlan)")
      #expect(!departedPlan.contains { $0.contains("SCAN artifacts") }, "\(departedPlan)")

      let classifyPlan = try Row.fetchAll(
        db, sql: "EXPLAIN QUERY PLAN SELECT \"streamID\", \"providerProvenance\" FROM \"artifacts\" WHERE \"contentPieceID\" = '\(pieceID.uuidString)' AND \"transport\" = 'gmail' ORDER BY \"acquiredAt\" DESC LIMIT 1")
        .map { $0["detail"] as String }
      #expect(classifyPlan.contains { $0.contains("SEARCH artifacts USING INDEX index_artifacts_on_contentPieceID") }, "\(classifyPlan)")
      #expect(!classifyPlan.contains { $0.contains("SCAN artifacts") }, "\(classifyPlan)")

      let unresolvedPlan = try Row.fetchAll(
        db, sql: "EXPLAIN QUERY PLAN SELECT \"id\", \"contentPieceID\", \"providerProvenance\" FROM \"artifacts\" WHERE \"transport\" = 'gmail' AND \"streamID\" IS NULL")
        .map { $0["detail"] as String }
      #expect(unresolvedPlan.contains { $0.contains("USING COVERING INDEX index_artifacts_for_screen_reads") }, "\(unresolvedPlan)")
    }
  }
}
