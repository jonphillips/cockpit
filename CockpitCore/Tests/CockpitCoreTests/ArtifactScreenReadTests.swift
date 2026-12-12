@testable import CockpitCore
import Foundation
import GRDB
import SQLiteData
import Synchronization
import Testing

struct ArtifactScreenReadTests {
  @Test("Live screen fetches do not select message bodies during a Mail write return")
  func observedFetchesAvoidBodiesDuringCommitReturn() async throws {
    let path = FileManager.default.temporaryDirectory
      .appendingPathComponent("cockpit-screen-read-\(UUID().uuidString).sqlite").path
    defer {
      try? FileManager.default.removeItem(atPath: path)
      try? FileManager.default.removeItem(atPath: path + "-wal")
      try? FileManager.default.removeItem(atPath: path + "-shm")
    }
    let statements = Mutex<[String]>([])
    var configuration = Configuration()
    configuration.prepareDatabase { db in
      db.trace(options: .statement) { event in
        guard case let .statement(statement) = event else { return }
        statements.withLock { $0.append(statement.sql) }
      }
    }
    let database = try DatabasePool(path: path, configuration: configuration)
    try CockpitMigrations.makeMigrator().migrate(database)
    let pieceID = UUID()
    let artifactID = UUID()
    try await database.write { db in
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(
          id: pieceID, kind: .email, title: "A message", publisher: "Publisher",
          emailTreatment: .newsletter, createdAt: .now))
      }.execute(db)
      try Artifact.insert {
        Artifact.Draft(Artifact(
          id: artifactID, transport: .gmail, providerID: "gmail:message",
          acquiredAt: .now, rawSourceText: String(repeating: "body", count: 12_500),
          providerIsUnread: false, contentPieceID: pieceID))
      }.execute(db)
    }

    let today = Fetch(wrappedValue: TodayRequest.Value(), TodayRequest(), database: database)
    let readingQueue = Fetch(
      wrappedValue: TodayReadingQueueRequest.Value(), TodayReadingQueueRequest(), database: database)
    let finds = Fetch(
      wrappedValue: PendingFindListRequest.Value(), PendingFindListRequest(), database: database)
    let list = Fetch(
      wrappedValue: ContentPieceListRequest.Value(), ContentPieceListRequest(), database: database)
    try await today.load()
    try await readingQueue.load()
    try await finds.load()
    try await list.load()
    statements.withLock { $0.removeAll() }

    try await database.write { db in
      try Artifact.find(artifactID).update { $0.providerIsUnread = #bind(true) }.execute(db)
    }

    let commitStatements = statements.withLock { $0 }
    #expect(!commitStatements.contains { $0.localizedCaseInsensitiveContains("rawSourceText") })
    withExtendedLifetime((today, readingQueue, finds, list)) {}
  }

  @Test("Screen artifact index is appended after the prior schema and covers the projection")
  func migrationAndCoveringPlan() throws {
    let database = try SQLiteData.defaultDatabase()
    let migrator = CockpitMigrations.makeMigrator()
    try migrator.migrate(database, upTo: "M6 S-l1 listed piece states")
    let pieceID = UUID()
    let artifactID = UUID()
    try database.write { db in
      try #sql("""
        INSERT INTO "contentPieces" ("id", "kind", "title", "publisher", "createdAt")
        VALUES (\(bind: pieceID), 'email', 'A message', 'Publisher', '2026-12-12 12:00:00')
        """).execute(db)
      try #sql("""
        INSERT INTO "artifacts"
          ("id", "transport", "providerID", "canonicalURL", "acquiredAt", "rawSourceText", "contentPieceID")
        VALUES (\(bind: artifactID), 'gmail', 'provider', NULL, '2026-12-12 12:00:00', 'large body', \(bind: pieceID))
        """).execute(db)
    }
    try migrator.migrate(database)

    try database.read { db in
      let rows = try ArtifactScreenRead.fetchAll(db)
      #expect(rows.count == 1)
      #expect(rows[0].id == artifactID)
      #expect(rows[0].providerID == "provider")
      #expect(rows[0].contentPieceID == pieceID)

      // Plan the SQL the app actually runs, not a hand-written copy of it.
      let traced = Mutex<[String]>([])
      db.trace(options: .statement) { event in
        guard case let .statement(statement) = event else { return }
        traced.withLock { $0.append(statement.expandedSQL) }
      }
      _ = try ArtifactScreenRead.fetchAll(db)
      _ = try RecentTrashRequest().fetch(db)
      db.trace(options: [], nil)
      let artifactReads = traced.withLock { $0 }.filter { $0.contains("\"artifacts\"") }
      #expect(artifactReads.count == 2)
      for sql in artifactReads {
        let details = try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN \(sql)").map { $0["detail"] as String }
        #expect(
          details.contains { $0.contains("artifacts USING COVERING INDEX index_artifacts_for_screen_reads") },
          "\(sql)\n\(details)")
      }
      let indexSQL = try #sql("""
        SELECT sql FROM sqlite_master
        WHERE type = 'index' AND name = 'index_artifacts_for_screen_reads'
        """, as: String.self).fetchOne(db)
      #expect(indexSQL?.contains("providerProvenance") == true)
    }
  }
}
