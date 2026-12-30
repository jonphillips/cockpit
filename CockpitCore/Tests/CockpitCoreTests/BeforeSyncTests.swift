@testable import CockpitCore
import Dependencies
import DependenciesTestSupport
import Foundation
import GRDB
import SQLiteData
import Testing

@Suite(.serialized, .dependencies { $0.uuid = .incrementing })
struct BeforeSyncTests {
  @Test func onlyRetainedMailIsShared() async throws {
    let device = try HuntDevice()
    try await device.launch()
    let mail = try await device.ingestMail(id: "unkept", subject: "Hello")
    try await device.sync()
    #expect(!device.hasCloudRecord(mail, "sharedContentPieces"))
    #expect(!device.hasCloudRecord(mail, "contentPieces"))
  }

  @Test(arguments: ["laterMemberships", "libraryMemberships", "editionEntries", "pendingFinds", "personalKnowledgeTeachings"])
  func eachAdmissionSharesItsPiece(table: String) async throws {
    let device = try HuntDevice()
    try await device.seedFeedPiece(1)
    try await device.database.write { db in
      let id = piece(1).uuidString.lowercased()
      let sql: String
      switch table {
      case "laterMemberships": sql = "INSERT INTO laterMemberships VALUES (?, '2026-01-01 00:00:00')"
      case "libraryMemberships": sql = "INSERT INTO libraryMemberships VALUES (?, '2026-01-01 00:00:00', 'explicit')"
      case "editionEntries":
        sql = "INSERT INTO editionEntries (contentPieceID, id, editionID, section, rank, firstAdmittedEditionID) VALUES (?, 'entry', 'edition', 'forYou', 1, 'edition')"
      case "pendingFinds":
        sql = "INSERT INTO pendingFinds (contentPieceID, id, kind, name, descriptor, rationale) VALUES (?, 'find', 'place', 'Name', 'Description', 'Reason')"
      default:
        sql = "INSERT INTO personalKnowledgeTeachings (contentPieceID, id, reason, createdAt) VALUES (?, 'teaching', 'Reason', '2026-01-01 00:00:00')"
      }
      try db.execute(sql: sql, arguments: [id])
      #expect(try SharedContentPiece.find(piece(1)).fetchOne(db) != nil)
    }
  }

  @Test func settingsTravelAndCorrectionsApplyOnce() async throws {
    let ipad = try HuntDevice()
    try await ipad.launch()
    let mail = try await ipad.ingestMail(id: "mail", subject: "Lunch?", sender: "Pat <pat@example.com>")
    try await ipad.database.write { db in
      _ = try EmailTreatmentOperations.setSenderOverride(.transactional, for: "pat@example.com", in: db)
      try StreamOperations.saveRoutingRule(ContentRoleRoutingRule(locator: "例え.example", role: .offers), in: db)
      try GmailDispositionPolicyOperations.establish(.loginCode, at: t0, in: db)
      try DailyLinkOperations.add(DailyLinkDraft(title: "Link", url: "https://example.com"), id: piece(8), at: t0, in: db)
    }
    try await ipad.sync()
    let iphone = try HuntDevice(cloudOf: ipad)
    try await iphone.launch()
    // This device already has its own Gmail evidence and classification.
    _ = try await iphone.ingestMail(id: "mail", subject: "Lunch?", sender: "Pat <pat@example.com>")
    try await iphone.fetch()
    try await iphone.database.write { db in
      #expect(try ContentRoleRoutingRule.find(ContentRoleRoutingRule.id(for: "例え.example")).fetchOne(db)?.role == .offers)
      #expect(try GmailDispositionPolicyOperations.enabledKinds(in: db) == [.loginCode])
      #expect(try DailyLink.find(piece(8)).fetchOne(db)?.title == "Link")
      #expect(try EmailSenderTreatmentOverride.fetchCount(db) == 1)
      #expect(try EmailTreatmentOperations.applyCorrectionsIfNeeded(in: db))
      #expect(try ContentPiece.find(mail).fetchOne(db)?.emailTreatment == .transactional)
      #expect(try !EmailTreatmentOperations.applyCorrectionsIfNeeded(in: db))
      _ = try EmailTreatmentOperations.setSenderOverride(.transactional, for: "pat@example.com", in: db)
      #expect(try EmailSenderTreatmentOverride.fetchCount(db) == 1)
    }
  }

  @Test func theSameCorrectionMadeOnBothBeforeSyncLeavesOneRow() async throws {
    let ipad = try HuntDevice()
    try await ipad.launch()
    let iphone = try HuntDevice(cloudOf: ipad)
    try await iphone.launch()
    for device in [ipad, iphone] {
      try await device.database.write { db in
        _ = try EmailTreatmentOperations.setSenderOverride(.transactional, for: "pat@example.com", in: db)
      }
    }
    try await ipad.sync()
    try await iphone.sync()
    try await ipad.fetch()
    for device in [ipad, iphone] {
      let rows = try await device.database.read { try EmailSenderTreatmentOverride.all.fetchAll($0) }
      #expect(rows.map(\.treatment) == [.transactional])
    }
  }

  @Test func aCorrectionOnASharedPieceReachesTheOtherDevice() async throws {
    let ipad = try HuntDevice()
    try await ipad.launch()
    try await ipad.poll()
    let id = try await ipad.onlyPieceID()
    try await ipad.database.write { try DestinationOperations.saveForLater(id, at: t0, in: $0) }
    try await ipad.sync()
    let iphone = try HuntDevice(cloudOf: ipad)
    try await iphone.launch()
    try await iphone.fetch()
    try await iphone.database.write {
      try EditionOperations.correctIsSubstantivePrimary(for: id, to: false, in: $0)
    }
    try await iphone.sync()
    try await ipad.fetch()
    let row = try #require(try await ipad.database.read { try ContentPiece.find(id).fetchOne($0) })
    #expect(row.isSubstantivePrimary == false)
    #expect(row.isSubstantivePrimaryCorrected)
  }

  @Test(arguments: [nil, true] as [Bool?])
  func aCorrectionOutlivesAnArrivingRow(arriving: Bool?) async throws {
    let ipad = try HuntDevice()
    try await ipad.launch()
    try await ipad.poll()
    let id = try await ipad.onlyPieceID()
    let iphone = try HuntDevice(cloudOf: ipad)
    try await iphone.launch()
    try await iphone.poll()
    try await iphone.database.write {
      try EditionOperations.correctIsSubstantivePrimary(for: id, to: false, in: $0)
    }
    try await ipad.database.write { db in
      try ContentPiece.find(id).update { $0.isSubstantivePrimary = #bind(arriving) }.execute(db)
      try DestinationOperations.saveForLater(id, at: t0, in: db)
    }
    try await ipad.sync()
    try await iphone.fetch()
    let row = try #require(try await iphone.database.read { try ContentPiece.find(id).fetchOne($0) })
    #expect(row.isSubstantivePrimary == false)
    #expect(row.isSubstantivePrimaryCorrected)
  }

  @Test func sharedColumnsMatchLocalColumns() async throws {
    let device = try HuntDevice()
    try await device.database.read { db in
      let local = Set(try String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('contentPieces')")) .subtracting(["id"])
      let shared = Set(try String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('sharedContentPieces')")) .subtracting(["contentPieceID"])
      #expect(local == shared)
    }
  }

  @Test func migrationPreservesPopulatedTables() throws {
    let db = try SQLiteData.defaultDatabase()
    let migrations = CockpitMigrations.makeMigrator()
    try migrations.migrate(db, upTo: "Preserve explicit primary material corrections")
    try db.write { db in
      try db.execute(sql: """
        INSERT INTO contentPieces (id, kind, title, publisher, createdAt) VALUES ('\(piece(1).uuidString.lowercased())', 'article', 'Title', 'Publisher', '2026-01-01 00:00:00');
        INSERT INTO laterMemberships VALUES ('\(piece(1).uuidString.lowercased())', '2026-01-01 00:00:00');
        INSERT INTO emailSenderTreatmentOverrides VALUES ('pat@example.com', 'transactional');
        INSERT INTO contentRoleRoutingRules VALUES ('例え.example', 'offers', 1, 0);
        INSERT INTO gmailDispositionPolicies VALUES ('loginCode', '2026-01-01 00:00:00', 1);
        INSERT INTO listedPieceStates VALUES ('\(piece(1).uuidString.lowercased())', '2026-01-01 00:00:00', '2026-01-02 00:00:00');
        """)
    }
    try migrations.migrate(db)
    try db.read { db throws -> Void in
      #expect(try SharedContentPiece.find(piece(1)).fetchOne(db)?.title == "Title")
      #expect(try EmailSenderTreatmentOverride.find(EmailSenderTreatmentOverride.id(for: "pat@example.com")).fetchOne(db)?.treatment == .transactional)
      #expect(try ContentRoleRoutingRule.find(ContentRoleRoutingRule.id(for: "例え.example")).fetchOne(db)?.role == .offers)
      #expect(try GmailDispositionPolicy.find(GmailDispositionPolicy.id(for: .loginCode)).fetchOne(db)?.enabled == true)
      #expect(try ListedPieceMark.find(ListedPieceMark.id(for: piece(1), mark: .opened)).fetchOne(db)?.markedAt != nil)
      #expect(try ListedPieceMark.find(ListedPieceMark.id(for: piece(1), mark: .dismissed)).fetchOne(db)?.markedAt != nil)
    }
  }
}
