@testable import CockpitCore
import Foundation
import SQLiteData
import Testing

struct EditionSyncMigrationTests {
  @Test func independentlyAdmittedLegacyEntriesConverge() async throws {
    let ipad = try HuntDevice()
    try await ipad.launch()
    let iphone = try HuntDevice(cloudOf: ipad)
    try await iphone.launch()
    let editionID = EditionDay.editionID(for: t0)
    let ids = [UUID(), UUID()]
    for (index, device) in [ipad, iphone].enumerated() {
      try await device.seedFeedPiece(1)
      try await device.database.write { db in
        try Edition.insert {
          Edition.Draft(Edition(id: editionID, date: EditionDay.start(of: t0), state: .open))
        }.execute(db)
        try EditionEntry.insert {
          EditionEntry.Draft(EditionEntry(
            id: ids[index], editionID: editionID, contentPieceID: piece(1), section: .forYou, rank: 1,
            entryState: index == 0 ? .dismissed : .admitted, firstAdmittedEditionID: editionID,
            resolution: index == 0 ? .dismissed : nil))
        }.execute(db)
      }
    }
    try await ipad.sync(thenFetch: false)
    try await iphone.sync()
    try await ipad.fetch()
    for device in [ipad, iphone] {
      let entries = try await device.database.read { try EditionEntry.fetchAll($0) }
      #expect(entries.count == 1)
      #expect(entries.first?.entryState == .dismissed)
      #expect(entries.first?.resolution == .dismissed)
    }
  }

  @Test(arguments: [false, true])
  func legacyDuplicatesKeepTheDerivedIDAndResolution(derivedFirst: Bool) async throws {
    let device = try HuntDevice()
    try await device.seedFeedPiece(1)
    let editionID = EditionDay.editionID(for: t0)
    let derived = EditionEntry.id(edition: editionID, piece: piece(1))
    let legacy = UUID()
    try await device.database.write { db in
      for id in derivedFirst ? [derived, legacy] : [legacy, derived] {
        let resolved = id == legacy
        try EditionEntry.insert {
          EditionEntry.Draft(EditionEntry(
            id: id, editionID: editionID, contentPieceID: piece(1), section: .forYou, rank: 1,
            entryState: resolved ? .dismissed : .admitted, firstAdmittedEditionID: editionID,
            resolution: resolved ? .dismissed : nil))
        }.execute(db)
      }
    }
    let entries = try await device.database.read { try EditionEntry.fetchAll($0) }
    #expect(entries.map(\.id) == [derived])
    #expect(entries.map(\.entryState) == [.dismissed])
    #expect(entries.map(\.resolution) == [.dismissed])
  }

  @Test func recomposeRestoresADismissedLegacyEntry() async throws {
    let device = try HuntDevice()
    try await device.seedFeedPiece(1)
    let editionID = EditionDay.editionID(for: t0)
    try await device.database.write { db in
      try Edition.insert {
        Edition.Draft(Edition(id: editionID, date: EditionDay.start(of: t0), state: .open))
      }.execute(db)
      try EditionEntry.insert {
        EditionEntry.Draft(EditionEntry(
          id: UUID(), editionID: editionID, contentPieceID: piece(1), section: .forYou, rank: 1,
          entryState: .dismissed, firstAdmittedEditionID: editionID, resolution: .dismissed))
      }.execute(db)
    }
    _ = try await device.compose(at: t0, force: true)
    let entries = try await device.database.read { try EditionEntry.fetchAll($0) }
    #expect(entries.map(\.id) == [EditionEntry.id(edition: editionID, piece: piece(1))])
    #expect(entries.map(\.entryState) == [.admitted])
    #expect(entries.map(\.resolution) == [nil])
  }

  @Test func backfillUsesStreamsAndResolutions() throws {
    let database = try SQLiteData.defaultDatabase()
    let migrator = CockpitMigrations.makeMigrator()
    try migrator.migrate(database, upTo: "Share only retained pieces and explicit settings")
    let editionID = EditionDay.editionID(for: t0)
    try database.write { db in
      for n in 1...3 {
        try CockpitCore.Stream.insert {
          CockpitCore.Stream.Draft(CockpitCore.Stream(
            id: stream(n), name: "Stream \(n)", publisher: "Publisher", transport: .rss,
            locator: "https://example.com/\(n)", isEssential: n == 1))
        }.execute(db)
        try ContentPiece.insert {
          ContentPiece.Draft(ContentPiece(
            id: piece(n), kind: .article, title: "Piece \(n)", publisher: "Publisher", createdAt: t0))
        }.execute(db)
        try Artifact.insert {
          Artifact.Draft(Artifact(
            id: UUID(), streamID: stream(n), transport: .rss, acquiredAt: t0, contentPieceID: piece(n)))
        }.execute(db)
      }
      for (n, section, state) in [(1, "forYou", "dismissed"), (2, "essentials", "carried"), (3, "forYou", "resolved")] {
        try db.execute(sql: """
          INSERT INTO editionEntries (id, editionID, contentPieceID, section, rank, entryState, firstAdmittedEditionID)
          VALUES (?, ?, ?, ?, 1, ?, ?)
          """, arguments: [
            UUID().uuidString.lowercased(), editionID.uuidString.lowercased(), piece(n).uuidString.lowercased(),
            section, state, editionID.uuidString.lowercased(),
          ])
      }
    }
    try migrator.migrate(database)
    try database.read { db in
      let entries = try EditionEntry.fetchAll(db).sorted { $0.contentPieceID.uuidString < $1.contentPieceID.uuidString }
      #expect(entries.map(\.isFromEssentialStream) == [true, false, false])
      #expect(entries.map(\.resolution) == [.dismissed, nil, .resolved])
    }
  }
}
