import Foundation
import Dependencies
import DependenciesTestSupport
import LLMClientKit
import Synchronization
import Testing
@testable import CockpitCore
import SQLiteData

@Suite(.serialized, .dependencies { $0.uuid = .incrementing })
struct EditionSyncTests {

  @Test func twoDevicesComposingTheSameDayShowEachPieceOnce() async throws {
    let (ipad, iphone) = try await pair { try await $0.seedFeedPiece(1) }
    let row = try #require(try await ipad.database.read { try ContentPiece.find(piece(1)).fetchOne($0) })
    try await iphone.database.write { db in
      try ContentPiece.insert { ContentPiece.Draft(row) }.execute(db)
    }
    try await iphone.seedArtifact(1)
    _ = try await ipad.compose(at: t0)
    _ = try await iphone.compose(at: t0)
    try await settle(ipad, iphone)
    for device in [ipad, iphone] {
      let entries = try await device.database.read { try EditionEntry.fetchAll($0) }
      #expect(entries.map(\.contentPieceID) == [piece(1)])
    }
  }

  @Test func aDismissalOutlivesAnotherDevicesDayBoundary() async throws {
    let (ipad, iphone) = try await pair { device in
      try await device.seedFeedPiece(1)
      _ = try await device.compose(at: t0)
    }
    try await iphone.seedArtifact(1)
    try await ipad.database.write { db in
      let entry = try #require(try EditionEntry.fetchOne(db))
      try EditionOperations.transition(entry.id, to: .dismissed, in: db)
    }
    _ = try await iphone.compose(at: t0 + day)
    try await iphone.sync()
    try await ipad.fetch()
    try await ipad.sync()
    let today = EditionDay.editionID(for: t0 + day)
    let (dayOne, dayTwo) = try await ipad.database.read { db in
      (
        try EditionEntry.where { $0.editionID.neq(today) }.fetchAll(db).map(\.entryState),
        try EditionEntry.where { $0.editionID.eq(today) }.fetchAll(db).map(\.entryState)
      )
    }
    #expect(dayOne == [.dismissed])
    #expect(dayTwo == [.dismissed])
  }

  @Test func anEditionThatArrivesLateStillCarriesItsEssentialPiece() async throws {
    let (ipad, iphone) = try await pair { _ in }
    try await ipad.seedFeedPiece(1, essential: true)
    _ = try await ipad.compose(at: t0)
    try await iphone.seedFeedPiece(2)
    _ = try await iphone.compose(at: t0 + day)
    try await settle(ipad, iphone)
    try await iphone.seedArtifact(1)
    _ = try await iphone.compose(at: t0 + 2 * day)
    let (dayOne, surfaced) = try await iphone.database.read { db in
      (
        try Edition.find(EditionDay.editionID(for: t0)).fetchOne(db)?.state,
        Set(try CurrentEditionRequest().fetch(db).entries.map(\.contentPieceID))
      )
    }
    #expect(dayOne == .closed)
    #expect(surfaced == [piece(1), piece(2)])
  }

  @Test func essentialEntriesNeverAgeOnADeviceWithoutTheArtifact() async throws {
    let (ipad, iphone) = try await pair { device in
      try await device.seedFeedPiece(1, essential: true)
      let editionID = EditionDay.editionID(for: t0)
      try await device.database.write { db in
        try ContentPiece.find(piece(1)).update { $0.isSubstantivePrimary = #bind(true) }.execute(db)
        try Edition.insert {
          Edition.Draft(Edition(id: editionID, date: EditionDay.start(of: t0), state: .open))
        }.execute(db)
        try EditionEntry.insert {
          EditionEntry.Draft(EditionEntry(
            id: UUID(), editionID: editionID, contentPieceID: piece(1), section: .essentials, rank: 1,
            firstAdmittedEditionID: editionID, timesCarried: EditionPolicy.carryoverBudget, isFromEssentialStream: true))
        }.execute(db)
      }
    }
    _ = try await iphone.compose(at: t0 + day)
    try await iphone.sync()
    try await ipad.fetch()
    let states = try await ipad.database.read { db in
      try EditionEntry.where { $0.editionID.eq(EditionDay.editionID(for: t0)) }.fetchAll(db).map(\.entryState)
    }
    #expect(states == [.carried])
  }

  @Test func syncedMailStaysOutOfTheEditionAndTheModel() async throws {
    let prompts = Mutex<[String]>([])
    let (ipad, iphone) = try await pair { device in
      let id = try await device.ingestMail(id: "m1", subject: "Biopsy results")
      try await device.database.write { try DestinationOperations.saveForLater(id, at: t0, in: $0) }
    }
    let mail = try await ipad.onlyPieceID()
    #expect(try await iphone.database.read { try ContentPiece.find(mail).fetchOne($0) } != nil)
    _ = try await iphone.compose(at: t0, onPrompt: { text in prompts.withLock { $0.append(text) } })
    let entries = try await iphone.database.read { try EditionEntry.fetchCount($0) }
    #expect(entries == 0)
    #expect(!prompts.withLock { $0 }.contains { $0.contains("Biopsy results") })
  }

  @Test func listedStoriesStayOutOfTheEditionOnTheOtherDevice() async throws {
    let (_, iphone) = try await pair { device in
      try await device.seedFeedPiece(1, handling: .listed)
      try await device.database.write { try DestinationOperations.saveForLater(piece(1), at: t0, in: $0) }
    }
    #expect(try await iphone.database.read { try ContentPiece.find(piece(1)).fetchOne($0) } != nil)
    _ = try await iphone.compose(at: t0)
    let entries = try await iphone.database.read { try EditionEntry.fetchCount($0) }
    #expect(entries == 0)
  }

  @Test func retainedMailAndListedStoriesNeverReachTheModel() async throws {
    let prompts = Mutex<[String]>([])
    let (_, iphone) = try await pair { device in
      try await device.seedFeedPiece(1, handling: .listed)
      let mail = try await device.ingestMail(id: "m2", subject: "Private message")
      try await device.database.write { db in
        try DestinationOperations.saveForLater(mail, at: t0, in: db)
        try DestinationOperations.saveForLater(piece(1), at: t0, in: db)
      }
    }
    try await iphone.seedFeedPiece(2)
    _ = try await iphone.compose(at: t0, onPrompt: { prompt in prompts.withLock { $0.append(prompt) } })
    let entries = try await iphone.database.read { try EditionEntry.fetchAll($0).map(\.contentPieceID) }
    #expect(entries == [piece(2)])
    #expect(!prompts.withLock { $0 }.contains { $0.contains("Private message") || $0.contains(piece(1).uuidString) })
  }

  @Test func recomposeUpdatesSurvivorsAndCanRestoreDismissedEntries() async throws {
    let device = try HuntDevice()
    try await device.seedFeedPiece(1)
    try await device.seedFeedPiece(2)
    _ = try await device.compose(at: t0)
    let id = EditionEntry.id(edition: EditionDay.editionID(for: t0), piece: piece(1))
    try await device.database.write { db in
      try EditionOperations.transition(id, to: .dismissed, in: db)
      try db.execute(sql: """
        CREATE TABLE entryChurn (operation TEXT);
        CREATE TRIGGER recordEntryDelete AFTER DELETE ON editionEntries BEGIN INSERT INTO entryChurn VALUES ('delete'); END;
        CREATE TRIGGER recordEntryInsert AFTER INSERT ON editionEntries BEGIN INSERT INTO entryChurn VALUES ('insert'); END;
        """)
    }
    _ = try await device.compose(at: t0, force: true, admit: [piece(1), piece(2)])
    let (entry, churn) = try await device.database.read { db in
      (try EditionEntry.find(id).fetchOne(db), try Int.fetchOne(db, sql: "SELECT count(*) FROM entryChurn"))
    }
    #expect(entry?.entryState == .admitted)
    #expect(entry?.resolution == nil)
    #expect(churn == 0)
  }

  @Test(arguments: [false, true])
  func resolutionEndsTwoCarries(saveForLater: Bool) async throws {
    let (ipad, iphone) = try await pair { device in
      try await device.seedFeedPiece(1)
      _ = try await device.compose(at: t0)
    }
    try await iphone.seedArtifact(1)
    let id = EditionEntry.id(edition: EditionDay.editionID(for: t0), piece: piece(1))
    try await ipad.database.write { db in
      if saveForLater {
        try EditionOperations.saveForLater(id, at: t0, in: db)
      } else {
        try EditionOperations.transition(id, to: .dismissed, in: db)
      }
    }
    _ = try await iphone.compose(at: t0 + day)
    _ = try await iphone.compose(at: t0 + 2 * day)
    try await iphone.sync()
    try await ipad.sync()
    try await iphone.fetch()
    for device in [ipad, iphone] {
      let states = try await device.database.read { db in
        try EditionEntry.fetchAll(db).map(\.entryState)
      }
      #expect(states.count == 3)
      #expect(states.allSatisfy { $0 == (saveForLater ? .resolved : .dismissed) })
    }
  }

  @Test func unjudgedCarryOpensWithoutAModelCall() async throws {
    let (_, iphone) = try await pair { device in
      try await device.seedFeedPiece(1, essential: true)
      _ = try await device.compose(at: t0)
    }
    let prompts = Mutex<[String]>([])
    _ = try await iphone.compose(at: t0 + day, onPrompt: { prompt in prompts.withLock { $0.append(prompt) } })
    let entries = try await iphone.database.read { try EditionEntry.fetchAll($0) }
    #expect(entries.count == 2)
    #expect(entries.map(\.isFromEssentialStream) == [true, true])
    #expect(prompts.withLock { $0.isEmpty })
  }

  @Test func nonEssentialStrayDoesNotReturnAfterSevenDays() async throws {
    let device = try HuntDevice()
    try await device.seedFeedPiece(1)
    _ = try await device.compose(at: t0)
    _ = try await device.compose(at: t0 + 8 * day)
    let entries = try await device.database.read { try EditionEntry.fetchAll($0) }
    #expect(entries.count == 1)
    #expect(entries.first?.entryState == .carried)
  }

  @Test func newlyEssentialStreamProtectsAnOldCarry() async throws {
    let device = try HuntDevice()
    try await device.seedFeedPiece(1)
    _ = try await device.compose(at: t0)
    try await device.database.write { db in
      try CockpitCore.Stream.find(stream(1)).update { $0.isEssential = true }.execute(db)
    }
    _ = try await device.compose(at: t0 + 8 * day)
    let entry = try await device.database.read { db in
      try EditionEntry.where { $0.editionID.eq(EditionDay.editionID(for: t0 + 8 * day)) }.fetchOne(db)
    }
    #expect(entry?.isFromEssentialStream == true)
    #expect(entry?.section == .essentials)
  }

  @Test func ordinaryComposeKeepsAnEntryThatArrivedBeforeItsEdition() async throws {
    let device = try HuntDevice()
    try await device.seedFeedPiece(1)
    let editionID = EditionDay.editionID(for: t0)
    let id = EditionEntry.id(edition: editionID, piece: piece(1))
    try await device.database.write { db in
      try EditionEntry.insert {
        EditionEntry.Draft(EditionEntry(
          id: id, editionID: editionID, contentPieceID: piece(1), section: .forYou, rank: 1,
          entryState: .dismissed, firstAdmittedEditionID: editionID, resolution: .dismissed))
      }.execute(db)
    }
    _ = try await device.compose(at: t0)
    let entry = try await device.database.read { try EditionEntry.find(id).fetchOne($0) }
    #expect(entry?.entryState == .dismissed)
    #expect(entry?.resolution == .dismissed)
  }

  @Test func emptyRecomposeRemovesIneligibleEntries() async throws {
    let device = try HuntDevice()
    try await device.seedFeedPiece(1)
    _ = try await device.compose(at: t0)
    try await device.database.write { db in
      try CockpitCore.Stream.find(stream(1)).update { $0.handling = #bind(StreamHandling.listed) }.execute(db)
    }
    _ = try await device.compose(at: t0, force: true)
    let count = try await device.database.read { try EditionEntry.fetchCount($0) }
    #expect(count == 0)
  }

  @Test func recomposeKeepsSyncedEntriesWithoutLocalArtifacts() async throws {
    let (ipad, iphone) = try await pair { device in
      try await device.seedFeedPiece(1)
      _ = try await device.compose(at: t0)
    }
    _ = try await iphone.compose(at: t0, force: true)
    try await iphone.sync()
    try await ipad.fetch()
    for device in [ipad, iphone] {
      let entries = try await device.database.read { try EditionEntry.fetchAll($0) }
      #expect(entries.map(\.contentPieceID) == [piece(1)])
    }
  }

  @MainActor @Test func openReaderHasNoEntryWhileYesterdaysIsCarried() async throws {
    let device = try HuntDevice()
    try await device.seedFeedPiece(1)
    _ = try await device.compose(at: t0)
    let model = withDependencies {
      $0.defaultDatabase = device.database
      $0.date.now = t0 + day
      $0.modelClient = StubModelClient { _ in throw URLError(.notConnectedToInternet) }
    } operation: { EditionModel() }
    try await model.$current.load()
    #expect(model.entry(for: piece(1))?.entryState == .admitted)
    await model.recompose()
    #expect(model.compositionState == .failed)
    try await model.$current.load()
    #expect(model.entries.map(\.entryState) == [.carried])
    #expect(model.entry(for: piece(1)) == nil)
  }

  private func pair(
    _ seed: @Sendable (HuntDevice) async throws -> Void
  ) async throws -> (HuntDevice, HuntDevice) {
    let ipad = try HuntDevice()
    try await ipad.launch()
    try await seed(ipad)
    try await ipad.sync()
    let iphone = try HuntDevice(cloudOf: ipad)
    try await iphone.launch()
    try await iphone.fetch()
    return (ipad, iphone)
  }

  private func settle(_ ipad: HuntDevice, _ iphone: HuntDevice) async throws {
    try await ipad.sync(thenFetch: false)
    try await iphone.fetch()
    try await iphone.sync(thenFetch: false)
    try await ipad.fetch()
  }
}
