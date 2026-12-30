import CloudKit
@testable import CockpitCore
import Dependencies
import DependenciesTestSupport
import Foundation
import GRDB
import LLMClientKit
@testable import SQLiteData
import Synchronization
import Testing

@Suite(.serialized, .dependencies { $0.uuid = UUIDGenerator { UUID() } })
struct HuntDispatchTests {
  /// Removing a piece from Later and adding it back, with a send starting in between.
  @Test func puttingAPieceBackInLaterDuringASendKeepsItInICloud() async throws {
    let ipad = try HuntDevice()
    try await ipad.launch()
    try await ipad.seedFeedPiece(1)
    try await ipad.database.write { try DestinationOperations.saveForLater(piece(1), at: t0, in: $0) }
    try await ipad.sync()
    try await ipad.database.write { db in
      // Restore after the send reads its queued delete, before it cleans up metadata.
      try db.execute(sql: "CREATE TEMP TABLE restoredLater AS SELECT * FROM laterMemberships")
      try DestinationOperations.removeFromLater(piece(1), in: db)
      try db.execute(sql: """
        CREATE TEMP TRIGGER restoreLater AFTER DELETE ON sqlitedata_icloud_pendingRecordZoneChanges
        BEGIN
          INSERT INTO laterMemberships SELECT * FROM restoredLater;
          DELETE FROM restoredLater;
        END
        """)
    }
    try await ipad.sendBatch()
    #expect(ipad.hasCloudRecord(piece(1), "laterMemberships"))
    #expect(try await ipad.metadataCount(piece(1), "laterMemberships") == 1)
    // The queue drain can consume the trigger's save. Deliver it without editing the row again.
    try await ipad.database.write { db in
      try db.execute(sql: "DROP TRIGGER restoreLater")
    }
    let recordID = CKRecord.ID(
      recordName: "\(piece(1).uuidString.lowercased()):laterMemberships", zoneID: ipad.engine.defaultZone.zoneID)
    ipad.engine.private.state.add(pendingRecordZoneChanges: [.saveRecord(recordID)])
    for _ in 1...3 { try await ipad.sync() }

    let local = try await ipad.database.read { try LaterMembership.find(piece(1)).fetchOne($0) }
    #expect(local != nil)
    #expect(ipad.engine.private.state.pendingRecordZoneChanges.isEmpty)
    #expect(ipad.hasCloudRecord(piece(1), "laterMemberships"))
  }

  /// Control, expected to pass: no send in between.
  @Test func controlPuttingAPieceBackInLater() async throws {
    let ipad = try HuntDevice()
    try await ipad.launch()
    try await ipad.seedFeedPiece(1)
    try await ipad.database.write { try DestinationOperations.saveForLater(piece(1), at: t0, in: $0) }
    try await ipad.sync()
    try await ipad.database.write { try DestinationOperations.removeFromLater(piece(1), in: $0) }
    try await ipad.database.write { try DestinationOperations.saveForLater(piece(1), at: t0, in: $0) }
    try await ipad.sync()
    #expect(ipad.hasCloudRecord(piece(1), "laterMemberships"))
  }

  @Test func followingAgainResumesSettingsAndAnEditedAddressCanBeFollowedSeparately() async throws {
    let device = try HuntDevice()
    try await device.database.write { db in
      let draft = StreamDraft(name: "Original", publisher: "Publisher", locator: "https://example.com/feed")
      let id = try StreamOperations.save(draft, in: db)
      try Stream.find(id).update { $0.isEssential = true }.execute(db)
      try StreamOperations.setFollowState(.stopped, for: id, in: db)
      var follow = draft
      follow.name = "Different name"
      #expect(try StreamOperations.save(follow, in: db) == id)
      let resumed = try #require(try Stream.find(id).fetchOne(db))
      #expect(resumed.name == "Original" && resumed.isEssential && resumed.followState == .active)
      var original = draft
      original.id = id
      var edited = original
      edited.locator = "https://example.com/other"
      try StreamOperations.save(edited, original: original, in: db)
      #expect(try StreamOperations.save(draft, in: db) != id)
      #expect(try Stream.fetchCount(db) == 2)
    }
  }

  @Test func followingAFeedHeldTwiceKeepsTheActiveOne() async throws {
    let device = try HuntDevice()
    try await device.database.write { db in
      for (n, state) in [(1, StreamFollowState.stopped), (2, .active)] {
        try CockpitCore.Stream.insert {
          CockpitCore.Stream.Draft(CockpitCore.Stream(id: stream(n), name: "Feed", publisher: "Publisher",
            transport: .rss, locator: "https://example.com/feed"))
        }.execute(db)
        try StreamOperations.setFollowState(state, for: stream(n), in: db)
      }
      let id = try StreamOperations.save(
        StreamDraft(name: "Feed", publisher: "Publisher", locator: "https://example.com/feed"), in: db)
      #expect(id == stream(2))
      #expect(try StreamOperations.activeStreams(in: db).map(\.id) == [stream(2)])
    }
  }

  @Test(arguments: [true, false]) func theLaterCorrectionWins(laterArrivesFirst: Bool) async throws {
    let device = try HuntDevice()
    func correction(_ n: Int, at date: Date) -> PersonalKnowledgeClaim {
      PersonalKnowledgeClaim(id: piece(n), kind: .taste, claim: "Claim \(n)", provenance: .correction,
        correctsID: piece(1), createdAt: date)
    }
    let original = PersonalKnowledgeClaim(id: piece(1), kind: .taste, claim: "Claim 1",
      provenance: .directTeaching, status: .superseded, supersededByID: piece(9), createdAt: t0)
    // The earlier correction has the higher ID, so only its date can lose it.
    let rows = [correction(9, at: t0 + 1), original, correction(2, at: t0 + 2)]
    try await device.database.write { db in
      for row in laterArrivesFirst ? rows.reversed() : rows {
        try PersonalKnowledgeClaim.insert { PersonalKnowledgeClaim.Draft(row) }.execute(db)
      }
      let claims = try PersonalKnowledgeClaim.fetchAll(db)
      #expect(claims.filter { $0.status == .current }.map(\.id) == [piece(2)])
      #expect(claims.filter { $0.status == .superseded }.allSatisfy { $0.supersededByID == piece(2) })
    }
  }

  @Test func normalizedStreamKeysPreserveDistinctFeeds() async throws {
    let device = try HuntDevice()
    try await device.database.write { db in
      let draft = StreamDraft(name: "Feed", publisher: "Publisher", locator: "https://example.com/feed",
        interestAreaName: "Food  and Wine")
      let id = try StreamOperations.save(draft, in: db)
      var edit = draft
      edit.id = id
      edit.locator = "https://example.com/other"
      try StreamOperations.save(edit, original: draft, in: db)
      var new = draft
      new.interestAreaName = "Food and Wine"
      let restored = try StreamOperations.save(new, in: db)
      new.locator = "https://example.com/feed:1"
      let literal = try StreamOperations.save(new, in: db)
      #expect(restored != literal)
      #expect(try InterestArea.fetchCount(db) == 1)
      let mail = StreamDraft(name: "Letters", publisher: "Publisher", transport: .gmail,
        locator: "Letters <letters.example.com>")
      let first = try StreamOperations.save(mail, in: db)
      var second = mail
      second.locator = "letters.example.com"
      #expect(try StreamOperations.save(second, in: db) == first)
    }
  }

  @Test func directGmailReturnReversesLocalDisposition() async throws {
    let device = try HuntDevice()
    let mail = try await device.seedMailbox("archive")
    let service = GmailDispositionService(client: HuntCalls().client, now: { t0 })
    _ = try await service.apply(.archive, toContentPieceID: mail, in: device.database)
    #expect(try await !device.isInToday(mail))
    try await device.deltaSync(to: "h2", changed: ["archive"])
    #expect(try await device.isInToday(mail))
  }

  @Test func resyncChecksHiddenDepartedMessages() async throws {
    let device = try HuntDevice()
    let mail = try await device.seedMailbox("hidden")
    let provider = GmailInboxIngestor.stableProviderID(accountID: "someone@example.com", messageID: "hidden")
    try await device.database.write { db in
      try TodayAttentionOperations.clearDeparted(providerIDs: [provider], at: t0, in: db)
    }
    let client = GmailInboxClient(currentInbox: { throw GmailInboxError.noResponse },
      readLabels: { _ in GmailInboxLabels(isUnread: false) })
    let changes = GmailInboxChangeSet(accountID: "someone@example.com", historyID: "h2",
      pageCount: 1, changes: [], unlistedMessageIDs: ["hidden"])
    let result = await GmailInboxIngestor(client: client).reconcileResyncDepartures(
      changes, at: t0, database: device.database, unlistedOnly: true)
    #expect(result.failures.isEmpty && result.reads == 1)
    #expect(try await device.isInToday(mail))
  }

  @Test func literalFeedIDIsTheSameOnAnotherDevice() async throws {
    let first = try HuntDevice(), second = try HuntDevice()
    let literal = try await first.database.write { db in
      let draft = StreamDraft(name: "Feed", publisher: "Publisher", locator: "https://example.com/feed")
      let id = try StreamOperations.save(draft, in: db)
      var edit = draft
      edit.id = id
      edit.locator = "https://example.com/other"
      try StreamOperations.save(edit, original: draft, in: db)
      try StreamOperations.save(draft, in: db)
      return try StreamOperations.save(
        StreamDraft(name: "Literal", publisher: "Publisher", locator: "https://example.com/feed:1"), in: db)
    }
    let other = try await second.database.write { db in
      try StreamOperations.save(
        StreamDraft(name: "Literal", publisher: "Publisher", locator: "https://example.com/feed:1"), in: db)
    }
    #expect(literal == other)
  }

  @Test func returningClearedMailReversesItsArchiveWithoutShowingIt() async throws {
    let device = try HuntDevice()
    let mail = try await device.seedMailbox("cleared")
    let provider = GmailInboxIngestor.stableProviderID(accountID: "someone@example.com", messageID: "cleared")
    let calls = HuntCalls()
    let service = GmailDispositionService(client: calls.client, now: { t0 })
    try await device.database.write { try TodayAttentionOperations.clear(mail, at: t0, in: $0) }
    _ = try await service.apply(.archive, toContentPieceID: mail, in: device.database)
    try await device.database.write { try TodayAttentionOperations.markReturned(providerID: provider, at: t0 + 1, in: $0) }
    #expect(try await !device.isInToday(mail))
    _ = try await service.apply(.archive, toContentPieceID: mail, in: device.database)
    #expect(calls.all == ["archive:cleared", "archive:cleared"])
  }

  @Test func archiveConfirmedDuringSyncRemainsActive() async throws {
    let device = try HuntDevice()
    let mail = try await device.seedMailbox("overlap")
    let clock = LockIsolated([t0 - 5, t0 + 5])
    let service = GmailDispositionService(client: HuntCalls().client, now: {
      clock.withValue { $0.removeFirst() }
    })
    let client = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse },
      inboxChangeSet: { account, _, _ in
        GmailInboxChangeSet(accountID: account, historyID: "h2", pageCount: 1,
          changes: [.init(id: "overlap", category: .primary)])
      },
      readLabels: { _ in
        _ = try await service.apply(.archive, toContentPieceID: mail, in: device.database)
        return GmailInboxLabels(isUnread: false)
      })
    _ = try await GmailInboxIngestor(client: client, now: { t0 }).ingest(into: device.database)
    #expect(try await !device.isInToday(mail))
    let active = try await device.database.read {
      try GmailDispositionOperations.activeDisposition(forContentPieceID: mail, in: $0)
    }
    #expect(active?.appliedAt == t0 + 5)
  }

  @Test func aSyncCannotReverseAnArchiveMadeAfterItStarted() async throws {
    let device = try HuntDevice()
    let mail = try await device.seedMailbox("race")
    let service = GmailDispositionService(client: HuntCalls().client, now: { t0 + 5 })
    let client = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse },
      inboxChangeSet: { account, _, _ in
        GmailInboxChangeSet(accountID: account, historyID: "h2", pageCount: 1,
          changes: [.init(id: "race", category: .primary)])
      },
      readLabels: { _ in
        _ = try await service.apply(.archive, toContentPieceID: mail, in: device.database)
        return GmailInboxLabels(isUnread: false)
      })
    _ = try await GmailInboxIngestor(client: client, now: { t0 }).ingest(into: device.database)
    #expect(try await !device.isInToday(mail))
    let active = try await device.database.read {
      try GmailDispositionOperations.activeDisposition(forContentPieceID: mail, in: $0)
    }
    #expect(active != nil)
  }

  @Test func expiredCursorDoesNotReadEveryHiddenMessage() async throws {
    let device = try HuntDevice()
    var mail: [ContentPiece.ID] = []
    for n in 0..<6 { mail.append(try await device.seedMailbox("resync-\(n)")) }
    try await device.database.write { db in
      for n in 0..<3 {
        let provider = GmailInboxIngestor.stableProviderID(accountID: "someone@example.com", messageID: "resync-\(n)")
        try TodayAttentionOperations.clearDeparted(providerIDs: [provider], at: t0, in: db)
      }
    }
    let service = GmailDispositionService(client: HuntCalls().client, now: { t0 })
    for id in mail.suffix(3) { _ = try await service.apply(.trash, toContentPieceID: id, in: device.database) }
    let calls = HuntCalls()
    let client = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse },
      inboxChangeSet: { _, _, _ in throw GmailInboxHistoryError.expiredCursor },
      inboxResync: { account, _ in
        GmailInboxChangeSet(accountID: account, historyID: "h2", pageCount: 1,
          changes: [.init(id: "resync-0", category: .primary)])
      },
      readLabels: { id in
        calls.add(id)
        return GmailInboxLabels(isUnread: false)
      })
    _ = try await GmailInboxIngestor(client: client, now: { t0 + 10 }).ingest(into: device.database)
    #expect(calls.all == ["resync-0"])
    #expect(try await device.isInToday(mail[0]))
  }

  @Test func correctingACorrectionRepairsItsSuccessor() async throws {
    let device = try HuntDevice()
    try await device.database.write { db in
      let rows = [
        PersonalKnowledgeClaim(id: piece(1), kind: .taste, claim: "One", provenance: .directTeaching,
          status: .superseded, supersededByID: piece(2), createdAt: t0),
        PersonalKnowledgeClaim(id: piece(2), kind: .taste, claim: "Two", provenance: .correction,
          status: .superseded, supersededByID: piece(3), correctsID: piece(1), createdAt: t0 + 1),
        PersonalKnowledgeClaim(id: piece(3), kind: .taste, claim: "Three", provenance: .correction,
          correctsID: piece(2), createdAt: t0 + 2),
        PersonalKnowledgeClaim(id: piece(4), kind: .taste, claim: "Four", provenance: .correction,
          correctsID: piece(2), createdAt: t0 + 3),
      ]
      for row in rows { try PersonalKnowledgeClaim.insert { PersonalKnowledgeClaim.Draft(row) }.execute(db) }
      try PersonalKnowledgeClaim.find(piece(2)).update { $0.supersededByID = #bind(piece(3)) }.execute(db)
      #expect(try PersonalKnowledgeClaim.find(piece(2)).fetchOne(db)?.supersededByID == piece(4))
      #expect(try PersonalKnowledgeClaim.fetchAll(db).filter { $0.status == .current }.map(\.id) == [piece(4)])
    }
  }

  @Test func offerFindIdentityIgnoresWordingAndPreservesDismissal() async throws {
    let mail = piece(912)
    let (ipad, iphone) = try await pair { device in
      try await device.database.write { db in
        try ContentPiece.insert {
          ContentPiece.Draft(ContentPiece(id: mail, kind: .email, title: "Offer", publisher: "Sender", createdAt: t0))
        }.execute(db)
        try DestinationOperations.saveForLater(mail, at: t0, in: db)
      }
    }
    for (device, name) in [(ipad, "Red"), (iphone, "Bottle")] {
      try await device.database.write { db in
        try ContentPiece.find(mail).update { $0.emailTreatment = #bind(EmailTreatment.offer) }.execute(db)
        try Artifact.insert {
          Artifact.Draft(Artifact(id: piece(913), transport: .gmail, providerID: "offer",
            acquiredAt: t0, rawSourceText: "An offer for wine.", contentPieceID: mail))
        }.execute(db)
      }
      let processor = offerProcessor(named: name)
      _ = try await processor.process(emailContentPieceIDs: [mail], in: device.database)
    }
    try await settle(ipad, iphone)
    try await ipad.database.write { db in
      let find = try #require(try PendingFind.fetchOne(db))
      try PendingFindOperations.dismiss(find.id, in: db)
      try EmailTreatmentDetails.find(mail).delete().execute(db)
    }
    _ = try await offerProcessor(named: "Third").process(emailContentPieceIDs: [mail], in: ipad.database)
    try await ipad.database.read { db in
      let find = try #require(try PendingFind.fetchOne(db))
      #expect(try PendingFind.fetchCount(db) == 1)
      #expect(find.state == .dismissed)
    }
  }

  @Test func clearedMailStaysClearedAndReturnedLoginCodesAreNotTrashed() async throws {
    let device = try HuntDevice()
    let mail = try await device.seedMailbox("code")
    try await device.markLoginCode(mail)
    let provider = GmailInboxIngestor.stableProviderID(accountID: "someone@example.com", messageID: "code")
    try await device.database.write { db in
      try TodayAttentionOperations.clearDeparted(providerIDs: [provider], at: t0, in: db)
    }
    try await device.deltaSync(to: "h2", changed: ["code"])
    #expect(try await device.isInToday(mail))
    try await device.database.write { db in
      try GmailDispositionPolicyOperations.establish(.loginCode, at: t0, in: db)
      #expect(try GmailDispositionPolicyOperations.matchingPieceIDs(in: db).isEmpty)
      try TodayAttentionOperations.clear(mail, at: t0, in: db)
      try TodayAttentionOperations.clearDeparted(providerIDs: [provider], at: t0, in: db)
    }
    try await device.deltaSync(to: "h3", changed: ["code"])
    #expect(try await !device.isInToday(mail))
  }

  @Test func correctingAClaimOnTwoDevicesLeavesOneCurrentClaim() async throws {
    let claim = UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!
    let (ipad, iphone) = try await pair { device in
      try await device.database.write { db in
        try PersonalKnowledgeOperations.teach(id: claim, kind: .taste, claim: "Likes tea", scope: nil, at: t0, in: db)
      }
    }
    for (device, text) in [(ipad, "Likes green tea"), (iphone, "Likes black tea")] {
      try await device.database.write { db in
        try PersonalKnowledgeOperations.correct(
          claim, with: .init(kind: .taste, claim: text), id: UUID(), at: t0, in: db)
      }
    }
    try await settle(ipad, iphone)
    let current = try await ipad.database.read { db in
      try PersonalKnowledgeClaim.fetchAll(db).filter { $0.status == .current }
    }
    #expect(current.count == 1)
    let original = try await ipad.database.read { try PersonalKnowledgeClaim.find(claim).fetchOne($0) }
    #expect(original?.supersededByID == current.first?.id)
  }

  @Test func followingOneFeedOnTwoDevicesLeavesOneStream() async throws {
    let (ipad, iphone) = try await pair { _ in }
    for device in [ipad, iphone] {
      try await device.database.write { db in
        try StreamOperations.save(
          StreamDraft(name: "Example", publisher: "Example", locator: "https://example.com/new", interestAreaName: "Wine"), in: db)
      }
    }
    try await settle(ipad, iphone)
    let (streams, areas) = try await ipad.database.read {
      (try CockpitCore.Stream.fetchCount($0), try InterestArea.fetchCount($0))
    }
    #expect(streams == 1)
    #expect(areas == 1)
  }


  @Test func confirmingAnOlderOfferCanApplyItsPolicyOnTheComposingDevice() async throws {
    try await withDependencies {
      $0.cockpitSyncEnabled = { true }
    } operation: {
      let device = try HuntDevice()
      let mail = try await device.ingestMail(id: "offer", subject: "Offer")
      let find = JudgmentFind(kind: "wine", name: "Red", descriptor: "d", rationale: "r", sourceURL: nil, hints: [:])
      try await device.database.write { db in
        try ComposingDeviceOperations.finishDownload(at: t0, in: db)
        try ComposingDeviceOperations.designate(name: "iPad", at: t0.addingTimeInterval(1), in: db)
        try ContentPiece.find(mail).update { $0.emailTreatment = #bind(EmailTreatment.offer) }.execute(db)
        try PendingFindOperations.persist([find], for: mail, in: db)
        try PendingFindOperations.confirm(PendingFindOperations.id(kind: "wine", name: "Red", sourceURL: nil, for: mail), in: db)
        try GmailDispositionPolicyOperations.establish(.offerWithFind, at: t0, in: db)
      }
      let calls = HuntCalls()
      let policy = GmailDispositionPolicyService(client: calls.client, now: { t0.addingTimeInterval(2) })
      _ = try await policy.applyEnabledPolicies(in: device.database)
      #expect(calls.all.isEmpty)
      _ = try await policy.applyEnabledPolicies(forContentPieceID: mail, in: device.database)
      #expect(calls.all == ["trash:offer"])
    }
  }

  @Test @MainActor func confirmingInTheReaderElsewhereLeavesTheMailToTheComposingDevice() async throws {
    try await withDependencies {
      $0.cockpitSyncEnabled = { true }
      $0.gmailDispositionClient = HuntCalls().client
    } operation: {
      let device = try HuntDevice()
      let mail = try await device.ingestMail(id: "offer", subject: "Offer")
      let find = JudgmentFind(kind: "wine", name: "Red", descriptor: "d", rationale: "r", sourceURL: nil, hints: [:])
      try await device.database.write { db in
        try ComposingDeviceOperations.finishDownload(at: t0, in: db)
        try ComposingDevice.insert {
          ComposingDevice.Draft(id: ComposingDeviceOperations.singletonID, deviceID: piece(99),
            deviceName: "iPad", designatedAt: t0)
        }.execute(db)
        try ContentPiece.find(mail).update { $0.emailTreatment = #bind(EmailTreatment.offer) }.execute(db)
        try PendingFindOperations.persist([find], for: mail, in: db)
        try GmailDispositionPolicyOperations.establish(.offerWithFind, at: t0, in: db)
      }
      try await withDependencies { $0.defaultDatabase = device.database } operation: {
        let model = ContentPieceReaderModel(contentPieceID: mail, dispositionQueue: GmailDispositionQueue())
        try await model.$content.load()
        try await model.$pendingFindContent.load()
        #expect(await !model.confirmPendingFind())
        #expect(model.pendingFind == nil)
      }
    }
  }

  @Test @MainActor func signingBackIntoAnotherAccountRequiresANewDownload() async throws {
    let defaults = UserDefaults.standard
    let keys = [CockpitSyncDelegate.previousAccountKey, CockpitCloudSync.disabledOnDeviceKey,
      CockpitCloudSync.configuration.enabledDefaultsKey, CockpitCloudSync.resetDownloadKey]
    let previous = keys.map { defaults.object(forKey: $0) }
    defer {
      for (key, value) in zip(keys, previous) {
        if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
      }
    }
    defaults.removeObject(forKey: CockpitSyncDelegate.previousAccountKey)
    defaults.removeObject(forKey: CockpitCloudSync.disabledOnDeviceKey)
    try await withDependencies {
      $0.cockpitSyncEnabled = { true }
    } operation: {
      let device = try HuntDevice()
      try await device.launch()
      try await device.database.write { try ComposingDeviceOperations.finishDownload(at: t0, in: $0) }
      let old = CKRecord.ID(recordName: "old"), other = CKRecord.ID(recordName: "other")
      await device.engine.handleEvent(.accountChange(changeType: .signOut(previousUser: old)),
        syncEngine: device.engine.private)
      await device.engine.handleEvent(.accountChange(changeType: .signIn(currentUser: old)),
        syncEngine: device.engine.private)
      #expect(device.engine.isRunning)
      #expect(!defaults.bool(forKey: CockpitCloudSync.disabledOnDeviceKey))
      await device.engine.handleEvent(.accountChange(changeType: .signOut(previousUser: old)),
        syncEngine: device.engine.private)
      await device.engine.handleEvent(.accountChange(changeType: .signIn(currentUser: other)),
        syncEngine: device.engine.private)
      #expect(!device.engine.isRunning)
      #expect(defaults.bool(forKey: CockpitCloudSync.disabledOnDeviceKey))
      CockpitCloudSync.enableOnThisDevice()
      #expect(!defaults.bool(forKey: CockpitCloudSync.disabledOnDeviceKey))
      #expect(try await device.database.read { try ComposingDeviceOperations.isWaiting(in: $0) })
      let prep = downloadPrep(for: device)
      _ = await prep.run(.init(trigger: .manualPrepare))
      #expect(try await device.database.read { try CockpitCore.Stream.fetchCount($0) } == 0)
    }
  }

  @Test func stoppedEngineCannotCompleteFirstDownload() async throws {
    try await withDependencies {
      $0.cockpitSyncEnabled = { true }
    } operation: {
      let device = try HuntDevice()
      await #expect(throws: ComposingDeviceOperations.DownloadError.self) {
        try await ComposingDeviceOperations.downloadIfNeeded(in: device.database, fetch: {}, isAvailable: { false })
      }
      #expect(try await device.database.read { try ComposingDeviceOperations.isWaiting(in: $0) })
    }
  }

  @Test @MainActor func startupOpensLocallyAndRetriesFailedDownloads() async throws {
    try await withDependencies {
      $0.cockpitSyncEnabled = { true }
    } operation: {
      let device = try HuntDevice()
      let attempts = Mutex(0)
      let startup = CockpitStartup(
        deviceName: "iPad", database: device.database, enabled: { true }, startEngine: { .started },
        fetch: {
          let attempt = attempts.withLock { $0 += 1; return $0 }
          if attempt == 1 { throw CancellationError() }
        }, isAvailable: { true }, stopEngine: {}, enableSync: {}, disableSync: {})
      await startup.start()
      #expect(!startup.ready)
      #expect(startup.error != nil)
      await startup.start()
      #expect(startup.ready)
      #expect(startup.error == nil)
      #expect(attempts.withLock { $0 } == 2)
    }
  }

  @Test @MainActor func startupCanUseLocalDataAfterDownloadFailure() async throws {
    let enabled = Mutex(true)
    try await withDependencies {
      $0.cockpitSyncEnabled = { enabled.withLock { $0 } }
    } operation: {
      let device = try HuntDevice()
      let startup = CockpitStartup(
        deviceName: "iPhone", database: device.database, enabled: { enabled.withLock { $0 } },
        startEngine: { .started }, fetch: { throw CancellationError() }, isAvailable: { false },
        stopEngine: {}, enableSync: { enabled.withLock { $0 = true } },
        disableSync: { enabled.withLock { $0 = false } })
      await startup.start()
      #expect(!startup.ready)
      #expect(startup.error != nil)
      startup.useWithoutCloud()
      #expect(startup.ready)
      #expect(!startup.syncEnabled)
      #expect(try await device.database.read { try !ComposingDeviceOperations.isWaiting(in: $0) })
    }
  }

  @Test(arguments: [true, false]) @MainActor
  func startupOpensWhenAnAccountChangeTurnsSyncOffMidway(duringStart: Bool) async throws {
    let enabled = Mutex(true)
    try await withDependencies {
      $0.cockpitSyncEnabled = { enabled.withLock { $0 } }
    } operation: {
      let device = try HuntDevice()
      let startup = CockpitStartup(
        deviceName: "iPad", database: device.database, enabled: { enabled.withLock { $0 } },
        startEngine: {
          if duringStart { enabled.withLock { $0 = false } }
          return .started
        },
        fetch: { enabled.withLock { $0 = false } }, isAvailable: { false },
        stopEngine: {}, enableSync: {}, disableSync: {})
      await startup.start()
      #expect(startup.ready)
      #expect(startup.error == nil)
      #expect(!startup.syncEnabled)
      #expect(try await device.database.read { try ComposingDeviceOperations.state(in: $0)?.firstDownloadAt } == nil)
    }
  }

  @Test @MainActor func downloadedStartupDoesNotWaitForCloud() async throws {
    try await withDependencies {
      $0.cockpitSyncEnabled = { true }
    } operation: {
      let device = try HuntDevice()
      try await device.database.write { try ComposingDeviceOperations.finishDownload(at: t0, in: $0) }
      let (stream, continuation) = AsyncStream<Void>.makeStream()
      let startup = CockpitStartup(
        deviceName: "iPhone", database: device.database, enabled: { true },
        startEngine: { for await _ in stream { break }; return .failed("offline") },
        fetch: {}, isAvailable: { false }, stopEngine: {}, enableSync: {}, disableSync: {})
      await startup.start()
      #expect(startup.ready)
      continuation.finish()
    }
  }

  @Test func switchingAccountsKeepsLocalDataAndDisablesSync() async throws {
    let key = CockpitCloudSync.disabledOnDeviceKey
    let previous = UserDefaults.standard.object(forKey: key)
    defer {
      if let previous { UserDefaults.standard.set(previous, forKey: key) }
      else { UserDefaults.standard.removeObject(forKey: key) }
    }
    let device = try HuntDevice()
    try await device.launch()
    try await device.database.write { try StreamOperations.insertSeedsIfMissing(in: $0) }
    await device.engine.handleEvent(
      .accountChange(changeType: .switchAccounts(
        previousUser: CKRecord.ID(recordName: "old"), currentUser: CKRecord.ID(recordName: "new"))),
      syncEngine: device.engine.private)
    #expect(UserDefaults.standard.bool(forKey: key))
    #expect(!device.engine.isRunning)
    #expect(try await device.database.read { try CockpitCore.Stream.fetchCount($0) } > 0)
  }

  @Test @MainActor func usingWithoutCloudUnblocksPreparation() async throws {
    let key = CockpitCloudSync.disabledOnDeviceKey
    let enabledKey = CockpitCloudSync.configuration.enabledDefaultsKey
    let previous = UserDefaults.standard.object(forKey: key)
    let previousEnabled = UserDefaults.standard.object(forKey: enabledKey)
    defer {
      if let previous { UserDefaults.standard.set(previous, forKey: key) }
      else { UserDefaults.standard.removeObject(forKey: key) }
      if let previousEnabled { UserDefaults.standard.set(previousEnabled, forKey: enabledKey) }
      else { UserDefaults.standard.removeObject(forKey: enabledKey) }
    }
    UserDefaults.standard.removeObject(forKey: key)
    try await withDependencies {
      $0.cockpitSyncEnabled = { !UserDefaults.standard.bool(forKey: key) }
    } operation: {
      let device = try HuntDevice()
      let prep = downloadPrep(for: device)
      _ = await prep.run(.init(trigger: .manualPrepare))
      #expect(try await device.database.read { try CockpitCore.Stream.fetchCount($0) } == 0)
      CockpitCloudSync.disableOnThisDevice()
      _ = await prep.run(.init(trigger: .manualPrepare))
      #expect(try await device.database.read { try CockpitCore.Stream.fetchCount($0) } > 0)
      #expect(try await device.database.read { try ComposingDeviceOperations.state(in: $0)?.firstDownloadAt } == nil)
    }
  }

  @Test func firstDownloadFailureWaitsAndOnlyIPadClaims() async throws {
    try await withDependencies {
      $0.cockpitSyncEnabled = { true }
    } operation: {
      let device = try HuntDevice()
      await #expect(throws: (any Error).self) {
        try await ComposingDeviceOperations.downloadIfNeeded(in: device.database) {
          throw CancellationError()
        }
      }
      #expect(try await device.database.read { try ComposingDeviceOperations.isWaiting(in: $0) })
      try await ComposingDeviceOperations.downloadIfNeeded(in: device.database, fetch: {})
      try await device.database.write { db in
        try ComposingDeviceOperations.claimIfIPad(name: "iPhone", in: db)
      }
      #expect(try await device.database.read { try ComposingDeviceOperations.designation(in: $0) } == nil)
      try await device.database.write { db in
        try ComposingDeviceOperations.claimIfIPad(name: "iPad", in: db)
      }
      #expect(try await device.database.read { try ComposingDeviceOperations.canCompose(in: $0) })
      #expect(try await device.database.read { try ComposingDeviceOperations.designation(in: $0)?.deviceName } == "iPad")
    }
  }

  @Test func nonComposingDevicePollsOnlyListedStreams() async throws {
    try await withDependencies {
      $0.cockpitSyncEnabled = { true }
    } operation: {
      let device = try HuntDevice()
      try await device.database.write { db in
        try ComposingDeviceOperations.finishDownload(at: t0, in: db)
        try ComposingDevice.insert {
          ComposingDevice.Draft(id: ComposingDeviceOperations.singletonID, deviceID: piece(99),
            deviceName: "iPad", designatedAt: t0)
        }.execute(db)
        try StreamOperations.insertSeedsIfMissing(in: db)
        try CockpitCore.Stream.find(StreamSeed.streams[0].id).update {
          $0.handling = #bind(StreamHandling.listed)
        }.execute(db)
      }
      let calls = HuntCalls()
      let client = FeedClient { url in
        calls.add(url.absoluteString)
        return Data("<rss><channel><title>Feed</title></channel></rss>".utf8)
      }
      _ = await FeedPollCoordinator.poll(maximumConcurrent: 4, totalTimeout: .seconds(2),
        client: client, database: device.database)
      #expect(calls.all == [StreamSeed.streams[0].locator])
    }
  }

  @Test func composingOnASecondDeviceLeavesTheFirstDevicesRunAlone() async throws {
    try await withDependencies {
      $0.cockpitSyncEnabled = { true }
    } operation: {
      let (ipad, iphone) = try await pair { device in
        try await device.seedFeedPiece(1)
        try await device.database.write { db in
          try ComposingDeviceOperations.finishDownload(at: t0, in: db)
          try ComposingDeviceOperations.designate(name: "iPad", at: t0, in: db)
        }
      }
      try await iphone.database.write { try ComposingDeviceOperations.finishDownload(at: t0, in: $0) }
      #expect(try await iphone.compose(at: t0) == .doesNotCompose)
      _ = try await ipad.compose(at: t0)
      let count = try await ipad.database.read { try EditionEntry.fetchCount($0) }
      #expect(count == 1)
    }
  }

  @Test func undoingAnArchiveBringsTheMessageBackOnTheOtherDevice() async throws {
    let ipad = try HuntDevice(), iphone = try HuntDevice()
    let mail = try await ipad.seedMailbox("m1")
    _ = try await iphone.seedMailbox("m1")
    let service = GmailDispositionService(client: HuntCalls().client, now: { t0 })
    let entry = try #require(try await service.apply(.archive, toContentPieceID: mail, in: ipad.database))
    _ = try await iphone.deltaSync(to: "h2", departed: ["m1"])
    try await service.undo(entry, in: ipad.database)
    _ = try await iphone.deltaSync(to: "h3", changed: ["m1"])
    #expect(try await ipad.isInToday(mail))
    #expect(try await iphone.isInToday(mail))
  }


  @Test func theOtherDevicesPolicyRespectsAnUndo() async throws {
    try await withDependencies {
      $0.cockpitSyncEnabled = { true }
    } operation: {
      let (ipad, iphone) = try await pair { device in
        try await device.database.write { db in
          try ComposingDeviceOperations.finishDownload(at: t0, in: db)
          try ComposingDeviceOperations.designate(name: "iPad", at: t0, in: db)
        }
      }
      let message = GmailInboxMessage(
        id: "code", threadID: "thread", headers: [.init(name: "From", value: "Sender <sender@example.com>")],
        bodyPlainText: "Code", labelIDs: ["INBOX"], internalDate: t0.addingTimeInterval(10))
      let snapshot = GmailInboxSnapshot(accountID: "someone@example.com", messages: [message])
      for device in [ipad, iphone] {
        let report = try await GmailInboxIngestor(
          client: GmailInboxClient(currentInbox: { snapshot }), now: { t0 }).ingest(into: device.database)
        try await device.markLoginCode(try #require(report.contentPieces.first).id)
        try await device.database.write { try GmailDispositionPolicyOperations.establish(.loginCode, at: t0, in: $0) }
      }
      let calls = HuntCalls()
      let policy = GmailDispositionPolicyService(client: calls.client, now: { t0.addingTimeInterval(20) })
      let entry = try #require(try await policy.applyEnabledPolicies(in: ipad.database).first)
      try await GmailDispositionService(client: calls.client, now: { t0.addingTimeInterval(20) })
        .undo(entry, in: ipad.database)
      _ = try await policy.applyEnabledPolicies(in: iphone.database)
      try await iphone.database.write { db in
        try ComposingDeviceOperations.finishDownload(at: t0, in: db)
        try ComposingDeviceOperations.designate(name: "iPhone", at: t0.addingTimeInterval(30), in: db)
      }
      let otherMessage = GmailInboxMessage(
        id: "other", threadID: "other-thread", headers: [.init(name: "From", value: "Sender <sender@example.com>")],
        bodyPlainText: "Code", labelIDs: ["INBOX"], internalDate: t0.addingTimeInterval(25))
      let otherSnapshot = GmailInboxSnapshot(accountID: "someone@example.com", messages: [otherMessage])
      let otherReport = try await GmailInboxIngestor(
        client: GmailInboxClient(currentInbox: { otherSnapshot }), now: { t0 }).ingest(into: ipad.database)
      try await ipad.markLoginCode(try #require(otherReport.contentPieces.first).id)
      try await iphone.sync()
      try await ipad.fetch()
      _ = try await policy.applyEnabledPolicies(in: iphone.database)
      _ = try await policy.applyEnabledPolicies(in: ipad.database)
      #expect(calls.all == ["trash:code", "untrash:code"])
    }
  }

  @Test @MainActor func aFreshDeviceDoesNotUndoEditsToTheStarterFeeds() async throws {
    try await withDependencies {
      $0.cockpitSyncEnabled = { true }
    } operation: {
      let ipad = try HuntDevice()
      try await ipad.launch()
      try await ipad.database.write { db in
        try StreamOperations.insertSeedsIfMissing(in: db)
        try StreamOperations.setFollowState(.stopped, for: StreamSeed.streams[2].id, in: db)
      }
      try await ipad.sync()
      let iphone = try HuntDevice(cloudOf: ipad)
      try await iphone.launch()
      let prep = downloadPrep(for: iphone)
      _ = await prep.run(.init(trigger: .manualPrepare))
      #expect(try await iphone.database.read { try CockpitCore.Stream.fetchCount($0) } == 0)
      try await iphone.fetch()
      try await iphone.database.write { try ComposingDeviceOperations.finishDownload(at: t0, in: $0) }
      _ = await prep.run(.init(trigger: .manualPrepare))
      try await iphone.sync()
      try await ipad.fetch()
      for device in [ipad, iphone] {
        #expect(try await device.database.read {
          try CockpitCore.Stream.find(StreamSeed.streams[2].id).fetchOne($0)?.followState
        } == .stopped)
      }
    }
  }

  @Test @MainActor func aFreshDeviceDoesNotReopenADecidedFind() async throws {
    try await withDependencies {
      $0.cockpitSyncEnabled = { true }
    } operation: {
      let ipad = try HuntDevice()
      try await ipad.launch()
      let mail = try await ipad.ingestMail(id: "offer", subject: "Offer")
      let find = JudgmentFind(kind: "wine", name: "Example Red", descriptor: "d", rationale: "r", sourceURL: nil, hints: [:])
      let id = PendingFindOperations.id(kind: "wine", name: "Example Red", sourceURL: nil, for: mail)
      try await ipad.database.write { db in
        try PendingFindOperations.persist([find], for: mail, in: db)
        try PendingFindOperations.dismiss(id, in: db)
      }
      try await ipad.sync()
      let iphone = try HuntDevice(cloudOf: ipad)
      try await iphone.launch()
      let calls = HuntCalls()
      let prep = downloadPrep(for: iphone) {
        do {
          try await iphone.database.write { db in try PendingFindOperations.persist([find], for: mail, in: db) }
          calls.add("processed")
        } catch { calls.add("failed") }
      }
      _ = await prep.run(.init(trigger: .manualPrepare))
      #expect(try await iphone.database.read { try PendingFind.fetchCount($0) } == 0)
      #expect(calls.all.isEmpty)
      try await iphone.fetch()
      try await iphone.database.write { try ComposingDeviceOperations.finishDownload(at: t0, in: $0) }
      _ = await prep.run(.init(trigger: .manualPrepare))
      #expect(calls.all == ["processed"])
      try await iphone.sync()
      try await ipad.fetch()
      for device in [ipad, iphone] {
        #expect(try await device.database.read { try PendingFind.find(id).fetchOne($0)?.state } == .dismissed)
      }
    }
  }

  @Test func signingOutOfICloudAndBackInKeepsMailInToday() async throws {
    let device = try HuntDevice()
    let mail = try await device.ingestMail(id: "m1", subject: "Lunch?")
    try await device.launch()
    try await device.database.write { try StreamOperations.insertSeedsIfMissing(in: $0) }
    await device.engine.handleEvent(
      .accountChange(changeType: .signOut(previousUser: CKRecord.ID(recordName: "previous"))),
      syncEngine: device.engine.private)
    #expect(try await device.database.read { try CockpitCore.Stream.fetchCount($0) } > 0)
    #expect(try await device.isInToday(mail))
  }

  @Test func redrivingACrashedCompositionKeepsTheEditionRow() async throws {
    let ipad = try HuntDevice()
    try await ipad.seedFeedPiece(1)
    let editionID = EditionDay.editionID(for: t0)
    try await ipad.database.write { db in
      try Edition.insert {
        Edition.Draft(Edition(id: editionID, date: EditionDay.start(of: t0), state: .composing))
      }.execute(db)
      try #sql("CREATE TABLE huntDeletes (id TEXT)").execute(db)
      try #sql("""
        CREATE TRIGGER huntEditionDeletes AFTER DELETE ON "editions"
        BEGIN INSERT INTO huntDeletes VALUES (old.id); END
        """).execute(db)
    }
    _ = try await ipad.compose(at: t0)
    let deletes = try await ipad.database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM huntDeletes") }
    #expect(deletes == 0)
  }

  @Test(arguments: [false, true])
  func theRebuiltEditionReachesTheOtherDevice(recompose: Bool) async throws {
    let ipad = try HuntDevice()
    try await ipad.launch()
    try await ipad.seedFeedPiece(1)
    let editionID = EditionDay.editionID(for: t0)
    if recompose {
      _ = try await ipad.compose(at: t0)
    } else {
      try await ipad.database.write { db in
        try Edition.insert {
          Edition.Draft(Edition(id: editionID, date: EditionDay.start(of: t0), state: .composing))
        }.execute(db)
      }
    }
    try await ipad.sync()
    _ = try await ipad.compose(at: t0, force: recompose)
    try await ipad.sync()
    let iphone = try HuntDevice(cloudOf: ipad)
    try await iphone.launch()
    try await iphone.fetch()
    let (state, entries) = try await iphone.database.read { db in
      (try Edition.find(editionID).fetchOne(db)?.state, try EditionEntry.fetchCount(db))
    }
    #expect(state == .open)
    #expect(entries == 1)
  }

  @Test func recomposeSurvivesASendThatStartsBetweenItsWrites() async throws {
    let ipad = try HuntDevice()
    try await ipad.launch()
    try await ipad.seedFeedPiece(1)
    _ = try await ipad.compose(at: t0)
    try await ipad.sync()
    let editionID = EditionDay.editionID(for: t0)
    let send = Mutex<Task<Void, any Error>?>(nil)
    let sawMetadataLoss = Mutex(false)
    let composer = EditionComposer(
      engine: JudgmentEngine(modelClient: huntStub()),
      reportProgress: { progress in
        switch progress {
        case .preparing:
          // `.preparing` came between recompose's delete and its insert when it made two writes.
          let task = await ipad.startSendBehindAWrite()
          send.withLock { $0 = task }
        case .classifyingCandidates:
          try? await send.withLock { $0 }?.value
          let metadata = try? await ipad.metadataCount(editionID, "editions")
          sawMetadataLoss.withLock { $0 = metadata == 0 }
        default: break
        }
      })
    // Makes the insert's write slow, as planning over 6,600 pieces is.
    try await ipad.slowInserts(into: "editions")
    _ = try await composer.recompose(now: t0, in: ipad.database)
    #expect(!sawMetadataLoss.withLock { $0 })
    try await ipad.sync()
    #expect(ipad.hasCloudRecord(editionID, "editions"))
  }

  @Test func aSyncedLoginCodeDoesNotStopThisDevicesTrashPolicy() async throws {
    let ipad = try HuntDevice()
    try await ipad.launch()
    let id = try await ipad.ingestMail(id: "a-code", subject: "Your code")
    try await ipad.markLoginCode(id)
    try await ipad.sync()
    let iphone = try HuntDevice(cloudOf: ipad)
    try await iphone.launch()
    try await iphone.fetch()
    let own = try await iphone.ingestMail(id: "b-code", subject: "Another code")
    try await iphone.markLoginCode(own)
    try await iphone.database.write { try GmailDispositionPolicyOperations.establish(.loginCode, at: t0, in: $0) }
    let calls = HuntCalls()
    _ = try? await GmailDispositionPolicyService(client: calls.client).applyEnabledPolicies(in: iphone.database)
    #expect(calls.all == ["trash:b-code"])
  }

  @Test func recomposingOfflineKeepsTodaysEdition() async throws {
    let device = try HuntDevice()
    try await device.seedFeedPiece(1)
    _ = try await device.compose(at: t0)
    let offline = StubModelClient { _ in throw URLError(.notConnectedToInternet) }
    let composer = EditionComposer(engine: JudgmentEngine(modelClient: offline))
    await #expect(throws: (any Error).self) { try await composer.recompose(now: t0, in: device.database) }
    let current = try await device.database.read { try CurrentEditionRequest().fetch($0) }
    #expect(current.edition?.state == .open)
    #expect(current.entries.count == 1)
  }

  @Test func oneMessageGmailNoLongerHasDoesNotStopTheTrashPolicy() async throws {
    let device = try HuntDevice()
    for id in ["gone", "code"] {
      try await device.markLoginCode(try await device.ingestMail(id: id, subject: id))
    }
    try await device.database.write { try GmailDispositionPolicyOperations.establish(.loginCode, at: t0, in: $0) }
    let calls = HuntCalls()
    var client = calls.client
    client.trash = { id in
      calls.add("trash:\(id)")
      if id == "gone" { throw GmailInboxError(status: 404, reason: nil, message: "Not found") }
    }
    let service = GmailDispositionPolicyService(client: client)
    for _ in 1...3 { _ = try? await service.applyEnabledPolicies(in: device.database) }
    #expect(calls.all.contains("trash:code"))
  }

  @Test func aDepartureThatCannotBeSavedIsTriedAgain() async throws {
    let device = try HuntDevice()
    let mail = try await device.seedMailbox("left")
    try await device.database.write { db in
      try #sql("""
        CREATE TRIGGER huntFull BEFORE INSERT ON "todayAttentions" BEGIN SELECT RAISE(ABORT, 'disk full'); END
        """).execute(db)
    }
    _ = try? await device.deltaSync(to: "h2", departed: ["left"])
    try await device.database.write { try #sql("DROP TRIGGER huntFull").execute($0) }
    let cursor = try await device.database.read { try GmailSyncState.all.fetchOne($0)?.historyID }
    #expect(cursor == "h1")
    // Gmail only repeats the departure if the cursor stayed put.
    _ = try await device.deltaSync(to: "h3", departed: cursor == "h1" ? ["left"] : [])
    #expect(try await !device.isInToday(mail))
  }

  @Test func anUnansweredDepartureCheckIsTriedAgain() async throws {
    let device = try HuntDevice()
    let mail = try await device.seedMailbox("left")
    let resync = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse },
      inboxChangeSet: { _, _, _ in throw GmailInboxHistoryError.expiredCursor },
      inboxResync: { account, _ in
        GmailInboxChangeSet(accountID: account, historyID: "h2", pageCount: 1, changes: [])
      },
      readLabels: { _ in throw GmailInboxError(status: 500, reason: nil, message: "temporary") })
    _ = try? await GmailInboxIngestor(client: resync).ingest(into: device.database)
    let cursor = try await device.database.read { try GmailSyncState.all.fetchOne($0)?.historyID }
    _ = try await device.deltaSync(to: "h3", departed: cursor == "h1" ? ["left"] : [])
    #expect(try await !device.isInToday(mail))
  }

  @Test func successfulRecomposeKeepsTheEditionAndItsSurvivingEntries() async throws {
    let device = try HuntDevice()
    try await device.seedFeedPiece(1)
    _ = try await device.compose(at: t0)
    let id = EditionDay.editionID(for: t0)
    try await device.database.write { db in
      try #sql("CREATE TABLE editionDeletes (id TEXT)").execute(db)
      try #sql("CREATE TRIGGER watchEditionDelete AFTER DELETE ON editions BEGIN INSERT INTO editionDeletes VALUES (old.id); END").execute(db)
    }
    let old = try await device.database.read { try EditionEntry.fetchAll($0) }
    _ = try await device.compose(at: t0, force: true)
    let (edition, entries) = try await device.database.read { db in
      (try Edition.find(id).fetchOne(db), try EditionEntry.fetchAll(db))
    }
    #expect(edition?.state == .open)
    #expect(entries.count == 1)
    #expect(entries.first?.contentPieceID == old.first?.contentPieceID)
    #expect(entries.first?.id == old.first?.id)
    let deletes = try await device.database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM editionDeletes") }
    #expect(deletes == 0)
  }

  @Test func aDismissalDuringRecomposeSurvivesOnce() async throws {
    let device = try HuntDevice()
    try await device.seedFeedPiece(1)
    _ = try await device.compose(at: t0)
    let entry = try #require(try await device.database.read { try EditionEntry.fetchOne($0) })
    let database = device.database
    let composer = EditionComposer(
      engine: JudgmentEngine(modelClient: huntStub()),
      reportProgress: { progress in
        if case .classifyingCandidates = progress {
          try? await database.write { try EditionOperations.transition(entry.id, to: .dismissed, in: $0) }
        }
      })
    _ = try await composer.recompose(now: t0, in: database)
    let entries = try await database.read { try EditionEntry.fetchAll($0) }
    #expect(entries.count == 1)
    #expect(entries.first?.id == entry.id)
    #expect(entries.first?.entryState == .dismissed)
  }

  @Test func aCancelledRecomposeKeepsTheOpenEdition() async throws {
    let device = try HuntDevice()
    try await device.seedFeedPiece(1)
    _ = try await device.compose(at: t0)
    let before = try await device.database.read { try EditionEntry.fetchAll($0) }
    let composer = EditionComposer(
      engine: JudgmentEngine(modelClient: huntStub()),
      reportProgress: { progress in
        if case .saving = progress { withUnsafeCurrentTask { $0?.cancel() } }
      })
    let database = device.database
    let task = Task { try await composer.recompose(now: t0, in: database) }
    await #expect(throws: CancellationError.self) { try await task.value }
    let after = try await database.read { try EditionEntry.fetchAll($0) }
    #expect(after == before)
  }

  @Test func policyCountsFailuresAndStopsOnRejectedAuthorization() async throws {
    let device = try HuntDevice()
    for id in ["gone", "failed", "ok", "no-artifact"] {
      try await device.markLoginCode(try await device.ingestMail(id: id, subject: id))
    }
    try await device.database.write { db in
      try GmailDispositionPolicyOperations.establish(.loginCode, at: t0, in: db)
    }
    let calls = HuntCalls()
    var client = calls.client
    client.trash = { id in
      if id == "gone" { throw GmailDispositionError(status: 404, reason: nil, message: nil) }
      if id == "failed" { throw GmailInboxError(status: 500, reason: nil, message: nil) }
      calls.add(id)
    }
    // Remove the device-local Artifact while leaving the synced message.
    try await device.database.write { db in
      let artifacts = try Artifact.where { $0.transport.eq(StreamTransport.gmail) }.fetchAll(db)
      for artifact in artifacts where artifact.providerID?.hasSuffix(":no-artifact") == true {
        try Artifact.find(artifact.id).delete().execute(db)
      }
    }
    let result = try await GmailDispositionPolicyService(client: client).runEnabledPolicies(in: device.database)
    #expect(result.result.trashed == 1)
    #expect(result.result.alreadyGone == 1)
    #expect(result.result.failed == 1)
    #expect(result.result.skipped == 1)
    #expect(result.entries.count == 1)
    // "gone" and "failed" still match, so a run that didn't stop would try both.
    let rejected = HuntCalls()
    client.trash = { id in
      rejected.add(id)
      throw GmailDispositionError(status: 401, reason: nil, message: nil)
    }
    let stopped = try await GmailDispositionPolicyService(client: client).runEnabledPolicies(in: device.database)
    #expect(stopped.result.stop == .authorization)
    #expect(stopped.result.failed == 0)
    #expect(rejected.all.count == 1)
  }

  @Test func aCancelledTrashRequestStopsThePolicyWithoutCountingAFailure() async throws {
    let device = try HuntDevice()
    for id in ["first", "second"] {
      try await device.markLoginCode(try await device.ingestMail(id: id, subject: id))
    }
    try await device.database.write { try GmailDispositionPolicyOperations.establish(.loginCode, at: t0, in: $0) }
    let calls = HuntCalls()
    var client = calls.client
    client.trash = { id in
      calls.add(id)
      withUnsafeCurrentTask { $0?.cancel() }
      throw URLError(.cancelled)
    }
    let service = GmailDispositionPolicyService(client: client)
    let database = device.database
    let result = try await Task { try await service.runEnabledPolicies(in: database).result }.value
    #expect(result.stop == .cancelled)
    #expect(result.failed == 0)
    #expect(calls.all.count == 1)
  }

  @Test func oldMorningPrepRecordsDecodeWithoutPolicyResults() throws {
    let run = MorningPrepRun(trigger: .backgroundRefresh, startedAt: t0)
    var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(run)) as? [String: Any])
    json.removeValue(forKey: "policyResult")
    let decoded = try JSONDecoder().decode(MorningPrepRun.self, from: JSONSerialization.data(withJSONObject: json))
    #expect(decoded.policyResult == nil)
  }

  @Test func unlistedMailIsCheckedOnlyWhenOnToday() async throws {
    let device = try HuntDevice()
    let snapshot = GmailInboxSnapshot(
      accountID: "someone@example.com", historyID: "h1",
      messages: ["still", "gone", "error"].map { id in
        GmailInboxMessage(
          id: id, threadID: "t-\(id)", headers: [.init(name: "Subject", value: id)],
          bodyPlainText: "Invented", labelIDs: ["INBOX", "UNREAD"])
      })
    _ = try await GmailInboxIngestor(client: .init(currentInbox: { snapshot }), now: { t0 })
      .ingest(into: device.database)
    let calls = HuntCalls()
    let client = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse },
      inboxChangeSet: { _, _, _ in
        GmailInboxChangeSet(accountID: "someone@example.com", historyID: "h2", pageCount: 1,
          changes: [], unlistedMessageIDs: ["still", "gone", "error", "unknown"])
      },
      readLabels: { id in
        calls.add(id)
        if id == "error" { throw GmailInboxError(status: 500, reason: nil, message: nil) }
        return GmailInboxLabels(isUnread: false, isInInbox: id == "still")
      })
    _ = try await GmailInboxIngestor(client: client, now: { t0 }).ingest(into: device.database)
    let (cursor, artifacts, rows) = try await device.database.read { db in
      (try GmailSyncState.all.fetchOne(db)?.historyID,
       try Artifact.where { $0.transport.eq(StreamTransport.gmail) }.fetchAll(db),
       try TodayRequest().fetch(db).rows)
    }
    #expect(cursor == "h1")
    #expect(Set(calls.all) == ["still", "gone", "error"])
    #expect(rows.count == 2)
    #expect(artifacts.first { $0.providerID?.hasSuffix(":still") == true }?.providerIsUnread == false)
  }


  @Test(arguments: [0, 1, 2])
  func listingTokensDetermineWhetherMissingMailIsDeparted(cutoff: Int) throws {
    let complete = Data(#"{"messages":[{"id":"listed"}]}"#.utf8)
    let partial = Data(#"{"messages":[{"id":"listed"}],"nextPageToken":"next"}"#.utf8)
    let primary = GmailInboxAPI.listing(try JSONDecoder().decode(GmailMessageList.self, from: cutoff == 1 ? partial : complete))
    let promotions = GmailInboxAPI.listing(try JSONDecoder().decode(GmailMessageList.self, from: cutoff == 2 ? partial : complete))
    let changes = GmailInboxAPI.changeSet(
      accountID: "a", historyID: "h", pageCount: 1, changedIDs: ["listed", "older"],
      primary: primary, promotions: promotions)
    #expect(changes.departedMessageIDs == (cutoff == 0 ? ["older"] : []))
    #expect(changes.unlistedMessageIDs == (cutoff == 0 ? [] : ["older"]))
  }

  @Test func aFailedRetryKeepsACrashedEditionRow() async throws {
    let device = try HuntDevice()
    try await device.seedFeedPiece(1)
    let id = EditionDay.editionID(for: t0)
    try await device.database.write { db in
      try Edition.insert {
        Edition.Draft(Edition(id: id, date: EditionDay.start(of: t0), state: .composing))
      }.execute(db)
      try #sql("CREATE TABLE editionDeletes (id TEXT)").execute(db)
      try #sql("CREATE TRIGGER watchEditionDelete AFTER DELETE ON editions BEGIN INSERT INTO editionDeletes VALUES (old.id); END").execute(db)
    }
    let composer = EditionComposer(engine: JudgmentEngine(modelClient: StubModelClient { _ in
      throw URLError(.notConnectedToInternet)
    }))
    await #expect(throws: (any Error).self) { try await composer.composeIfNeeded(now: t0, in: device.database) }
    _ = try await device.compose(at: t0)
    let deletes = try await device.database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM editionDeletes") }
    #expect(deletes == 0)
  }


  @Test func cancelledFirstComposeCannotDeleteItsRetry() async throws {
    let device = try HuntDevice()
    try await device.seedFeedPiece(1)
    let (started, signal) = AsyncStream.makeStream(of: Int.self)
    let (firstGate, releaseFirst) = AsyncStream.makeStream(of: Void.self)
    let (secondGate, releaseSecond) = AsyncStream.makeStream(of: Void.self)
    let database = device.database
    let first = EditionComposer(engine: JudgmentEngine(modelClient: huntStub()), reportProgress: { progress in
      if case .classifyingCandidates = progress {
        signal.yield(1)
        for await _ in firstGate { break }
      }
    })
    let second = EditionComposer(engine: JudgmentEngine(modelClient: huntStub()), reportProgress: { progress in
      if case .classifyingCandidates = progress {
        signal.yield(2)
        for await _ in secondGate { break }
      }
    })
    var events = started.makeAsyncIterator()
    let initial = Task { try await first.composeIfNeeded(now: t0, in: database) }
    _ = await events.next()
    initial.cancel()
    let retry = Task { try await second.composeIfNeeded(now: t0, in: database) }
    _ = await events.next()
    releaseFirst.yield()
    _ = try? await initial.value
    let id = EditionDay.editionID(for: t0)
    let state = try await database.read { try Edition.find(id).fetchOne($0)?.state }
    #expect(state == nil)
    releaseSecond.yield()
    _ = try await retry.value
    let final = try await database.read { try Edition.find(id).fetchOne($0)?.state }
    #expect(final == .open)
    signal.finish()
    releaseFirst.finish()
    releaseSecond.finish()
  }

  @Test func savingForLaterDuringRecomposeStillWritesClassification() async throws {
    let device = try HuntDevice()
    try await device.seedFeedPiece(1)
    _ = try await device.compose(at: t0)
    let entry = try #require(try await device.database.read { try EditionEntry.fetchOne($0) })
    let database = device.database
    try await database.write { db in
      try ContentPiece.find(entry.contentPieceID).update { $0.summary = #bind("old") }.execute(db)
    }
    let composer = EditionComposer(engine: JudgmentEngine(modelClient: huntStub()), reportProgress: { progress in
      if case .classifyingCandidates = progress {
        try? await database.write { try EditionOperations.saveForLater(entry.id, at: t0, in: $0) }
      }
    })
    _ = try await composer.recompose(now: t0, in: database)
    let (state, summary) = try await database.read { db in
      (try EditionEntry.find(entry.id).fetchOne(db)?.entryState,
       try ContentPiece.find(entry.contentPieceID).fetchOne(db)?.summary)
    }
    #expect(state == .resolved)
    #expect(summary == "s")
  }

  @Test @MainActor func savingAnOpenStreamEditorKeepsAnotherDevicesEdit() async throws {
    let (ipad, iphone) = try await pair { try await $0.seedFeedPiece(1) }
    try await ipad.database.write { db in
      try CockpitCore.Stream.find(stream(1)).update { $0.isGrabBag = true }.execute(db)
    }
    let model = withDependencies { $0.defaultDatabase = ipad.database } operation: { FollowingModel() }
    try await model.$following.load()
    model.editButtonTapped(try #require(model.rows.first))
    try await iphone.database.write { db in
      try CockpitCore.Stream.find(stream(1)).update { $0.isEssential = true }.execute(db)
    }
    try await iphone.sync()
    try await ipad.fetch()
    model.editingStream?.name = "Renamed"
    await model.saveEditingButtonTapped()
    let row = try #require(try await ipad.database.read { try CockpitCore.Stream.find(stream(1)).fetchOne($0) })
    #expect(row.name == "Renamed")
    #expect(row.isEssential)
    #expect(row.isGrabBag)
  }
  @Test func pollingAnUnchangedFeedQueuesNothing() async throws {
    let ipad = try HuntDevice()
    try await ipad.launch()
    try await ipad.poll()
    let id = try await ipad.onlyPieceID()
    try await ipad.database.write { try DestinationOperations.saveForLater(id, at: t0, in: $0) }
    try await ipad.sync()
    #expect(ipad.hasCloudRecord(id, "sharedContentPieces"))
    #expect(ipad.engine.private.state.pendingRecordZoneChanges.isEmpty)
    try await ipad.poll()
    #expect(ipad.engine.private.state.pendingRecordZoneChanges.isEmpty)
  }
  @Test func jonsPrimaryMaterialCorrectionOutlivesTheNextEdition() async throws {
    let device = try HuntDevice()
    try await device.seedFeedPiece(1)
    _ = try await device.compose(at: t0)
    let pieceID = try await device.onlyPieceID()
    try await device.database.write { db in
      let entry = try #require(try EditionEntry.fetchOne(db))
      try EditionOperations.correctIsSubstantivePrimary(entry.id, to: false, in: db)
    }
    _ = try await device.compose(at: t0 + 86_400)
    let value = try await device.database.read { try ContentPiece.find(pieceID).fetchOne($0)?.isSubstantivePrimary }
    #expect(value == false)
  }
  private func offerProcessor(named name: String) -> EmailTreatmentProcessor {
    EmailTreatmentProcessor(modelClient: StubModelClient { _ in
      ModelResponse(text: """
        {"summary":"A wine offer.","find":{"kind":"wine","name":"\(name)","descriptor":"d","rationale":"r"}}
        """)
    })
  }

  private func settle(_ ipad: HuntDevice, _ iphone: HuntDevice) async throws {
    try await ipad.sync(thenFetch: false)
    try await iphone.fetch()
    try await iphone.sync(thenFetch: false)
    try await ipad.fetch()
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
  @Test func pollingAFeedOnAFreshDeviceKeepsTheJudgment() async throws {
    let ipad = try HuntDevice()
    try await ipad.launch()
    try await ipad.poll()
    let id = try await ipad.onlyPieceID()
    try await ipad.database.write { db in
      try ContentPiece.find(id).update {
        $0.summary = #bind("A summary")
        $0.subjects = #bind(#"["cities"]"#)
        $0.isSubstantivePrimary = #bind(true)
      }.execute(db)
    }
    try await ipad.database.write { try DestinationOperations.saveForLater(id, at: t0, in: $0) }
    try await ipad.sync()
    let iphone = try HuntDevice(cloudOf: ipad)
    try await iphone.launch()
    try await iphone.poll(at: t0 + day)
    try await iphone.sync()
    try await ipad.fetch()
    for device in [ipad, iphone] {
      let row = try #require(try await device.database.read { try ContentPiece.find(id).fetchOne($0) })
      #expect(row.summary == "A summary")
      #expect(row.subjects == #"["cities"]"#)
      #expect(row.isSubstantivePrimary == true)
      #expect(row.createdAt == t0)
    }
  }
  @Test @MainActor func openingAStoryBeforeTheFirstFetchKeepsItsDismissal() async throws {
    let (ipad, iphone) = try await pair {
      try await $0.seedFeedPiece(1, handling: .listed)
      try await $0.database.write { try DestinationOperations.saveForLater(piece(1), at: t0, in: $0) }
    }
    try await iphone.seedArtifact(1)
    try await ListedFeedsModel(database: ipad.database, now: { t0 }).dismiss(id: piece(1))
    try await ipad.sync()
    try await ListedFeedsModel(database: iphone.database, now: { t0 }).recordOpened(id: piece(1))
    try await iphone.sync()
    try await ipad.fetch()
    let row = try await ipad.database.read { try ListedPieceMark.find(ListedPieceMark.id(for: piece(1), mark: .dismissed)).fetchOne($0) }
    #expect(row?.markedAt != nil)
  }
  @Test func aSenderCorrectionSurvivesTheOtherDevicesIngest() async throws {
    let ipad = try HuntDevice()
    try await ipad.launch()
    let mail = try await ipad.ingestMail(id: "m1", subject: "Lunch?", sender: "Pat <pat@example.com>")
    try await ipad.database.write { db in
      try DestinationOperations.saveForLater(mail, at: t0, in: db)
      _ = try EmailTreatmentOperations.setSenderOverride(.transactional, for: "pat@example.com", in: db)
    }
    try await ipad.sync()
    let iphone = try HuntDevice(cloudOf: ipad)
    try await iphone.launch()
    try await iphone.fetch()
    _ = try await iphone.ingestMail(id: "m1", subject: "Lunch?", sender: "Pat <pat@example.com>")
    try await iphone.sync()
    try await ipad.fetch()
    let treatment = try await ipad.database.read { try ContentPiece.find(mail).fetchOne($0)?.emailTreatment }
    #expect(treatment == .transactional)
  }
}


@MainActor
private func downloadPrep(
  for device: HuntDevice, process: @escaping @Sendable () async -> Void = {}
) -> MorningPrep {
  let database = device.database
  return MorningPrep(client: MorningPrepClient(
    isWaitingForDownload: {
      (try? await database.read { try ComposingDeviceOperations.isWaiting(in: $0) }) ?? true
    },
    lastMailSync: { nil }, syncMail: { 0 }, lastFeedPoll: { nil },
    pollFeeds: { _, _ in
      do {
        try await database.write { try StreamOperations.insertSeedsIfMissing(in: $0) }
        return (1, 1)
      } catch { return (0, 1) }
    },
    processOffers: { _ in await process(); return (0, 0) }
  ), store: .inMemory())
}
