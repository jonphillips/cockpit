@testable import CockpitCore
import CustomDump
import Dependencies
import DependenciesTestSupport
import Foundation
import Observation
import SQLiteData
import Sharing
import Synchronization
import Testing

@Suite(.serialized, .dependencies {
  try $0.bootstrapDatabase()
  $0.date.now = Date(timeIntervalSince1970: 10_000)
  $0.defaultAppStorage = .inMemory
})
@MainActor
struct TodayModelTests {
  @Dependency(\.defaultDatabase) private var database

  @Test("Section and queue caches follow observable inputs")
  func cachedSections() async throws {
    try await seed(UUID(7_992), treatment: .personal, receivedAt: 9_992)
    let disposition = GmailDispositionQueue()
    let today = TodayModel(dispositionQueue: disposition)
    let queue = TodayReadingQueueModel(dispositionQueue: disposition)
    try await today.$content.load()
    try await queue.$content.load()
    _ = today.sections
    _ = queue.rows
    let sectionCache = try #require(today.sectionsCache?.identity)
    let queueCache = try #require(queue.rowsCache?.identity)
    _ = today.sections
    _ = queue.rows
    #expect(today.sectionsCache?.identity == sectionCache)
    #expect(queue.rowsCache?.identity == queueCache)

    func observe(_ read: () -> Void) -> @Sendable () -> Bool {
      let changed = Mutex(false)
      withObservationTracking { read() } onChange: { changed.withLock { $0 = true } }
      return { changed.withLock { $0 } }
    }
    let expanded = observe { _ = today.sections }
    today.expand(.forYou)
    #expect(expanded())
    _ = today.sections
    #expect(today.sectionsCache?.identity != sectionCache)

    let todayOrder = observe { _ = today.sections }
    let queueOrder = observe { _ = queue.rows }
    today.setOpinionRowOrder(.newestFirst)
    #expect(todayOrder())
    #expect(queueOrder())
    _ = queue.rows
    #expect(queue.rowsCache?.identity != queueCache)

    let todayRows = observe { _ = today.sections }
    let queueRows = observe { _ = queue.rows }
    try await seed(UUID(7_993), treatment: .personal, receivedAt: 9_993)
    try await today.$content.load()
    try await queue.$content.load()
    #expect(todayRows())
    #expect(queueRows())
    #expect(today.sections.first?.rows.count == 2)
    #expect(queue.rows.count == 2)

    let todayHidden = observe { _ = today.sections }
    let queueHidden = observe { _ = queue.rows }
    disposition.submit(.archive, contentPieceIDs: [UUID(7_992)])
    #expect(todayHidden())
    #expect(queueHidden())
    #expect(today.sections.first?.rows.map(\.id) == [UUID(7_993)])
    #expect(queue.rows.map(\.id) == [UUID(7_993)])
  }

  @Test("Tap requests the selected email at its saved size and skips a bodyless row")
  func quickLookRequest() async throws {
    let id = UUID(7_990)
    let provenance = """
      {"accountID":"jon","messageID":"m","threadID":"t","listID":"letters.example.com",
       "toRecipientCount":1,"ccRecipientCount":0}
      """
    let artifactID = try await seed(
      id, treatment: .newsletter, receivedAt: 9_990, providerProvenance: provenance)
    let emptyID = UUID(7_991)
    let emptyArtifact = try await seed(emptyID, treatment: .newsletter, receivedAt: 9_991)
    try await database.write { db in
      try Artifact.find(emptyArtifact).update { $0.rawSourceText = #bind(nil as String?) }.execute(db)
    }
    let preferences = EmailZoomPreferenceStore.inMemory()
    preferences.setAdjustmentStep(2, for: "letters.example.com")
    await withDependencies {
      $0.emailZoomPreferenceStore = preferences
    } operation: {
      let loader = QuickLookTapLoader()
      var requests: [QuickLookHTMLRequest?] = []
      let first = loader.start(id: id) { requests.append($0) }
      #expect(loader.pendingID == id)
      await first.value
      let second = loader.start(id: emptyID) { requests.append($0) }
      await second.value
      #expect(requests == [QuickLookHTMLRequest(rawHTML: "Body", adjustmentStep: 2), nil])
    }
    let artifact = try await database.read { db in try Artifact.find(artifactID).fetchOne(db) }
    #expect(artifact?.providerIsUnread == nil)
  }

  @Test("Today keeps arrival order inside the role-oriented surface")
  func hierarchy() async throws {
    let personalEarly = UUID(7_001)
    let personalLate = UUID(7_002)
    let newsletter = UUID(7_003)
    let offer = UUID(7_004)
    let grabBag = UUID(7_005)
    let transactional = UUID(7_006)
    try await seed(personalEarly, treatment: .personal, receivedAt: 1)
    try await seed(personalLate, treatment: .personal, receivedAt: 2)
    try await seed(newsletter, treatment: .newsletter, receivedAt: 3)
    try await seed(offer, treatment: .offer, receivedAt: 4)
    try await seed(grabBag, treatment: .grabBag, receivedAt: 5)
    try await seed(transactional, treatment: .transactional, receivedAt: 6)

    let model = TodayModel()
    try await model.$content.load()
    try await model.$offers.load()

    expectNoDifference(model.sections.map(\.role), [.forYou, .transactional])
    expectNoDifference(
      model.sections[0].rows.map(\.id),
      [grabBag, newsletter, personalLate, personalEarly])
    expectNoDifference(model.offerDoors.map(\.count), [1])
    expectNoDifference(model.sections[1].rows.map(\.id), [transactional])
  }

  @Test("Today and Process share the per-device Opinion order and retain selection")
  func opinionOrderMatchesProcess() async throws {
    let alphaOld = UUID(7_050)
    let beta = UUID(7_051)
    let alphaNew = UUID(7_052)
    try await seed(
      alphaOld, treatment: .newsletter, receivedAt: 100,
      publisher: "Original Publisher", creator: "Alpha <alpha@example.com>",
      locator: "list.washingtonpost.com/opinions")
    try await seed(
      beta, treatment: .newsletter, receivedAt: 300,
      publisher: "Beta <beta@example.com>", locator: "list.washingtonpost.com/opinions")
    try await seed(
      alphaNew, treatment: .newsletter, receivedAt: 200,
      publisher: "Original Publisher", creator: "Alpha <alpha@example.com>",
      locator: "list.washingtonpost.com/opinions")
    let newsAlpha = UUID(7_053)
    let newsZeta = UUID(7_054)
    try await seed(
      newsAlpha, treatment: .newsletter, receivedAt: 400,
      publisher: "Alpha News", locator: "list.washingtonpost.com/morning")
    try await seed(
      newsZeta, treatment: .newsletter, receivedAt: 500,
      publisher: "Zeta News", locator: "list.washingtonpost.com/morning")

    let model = TodayModel()
    try await model.$content.load()
    let todayOpinion = try #require(model.sections.first { $0.role == .opinion })
    expectNoDifference(todayOpinion.rows.map(\.id), [alphaNew, alphaOld, beta])
    let dailyNewsIDs = { model.sections.first { $0.role == .dailyNews }?.rows.map(\.id) }
    expectNoDifference(dailyNewsIDs(), [newsZeta, newsAlpha])

    let queue = TodayReadingQueueModel()
    try await queue.$content.load()
    expectNoDifference(queue.rows.filter { $0.role == .opinion }.map(\.id), todayOpinion.rows.map(\.id))
    _ = try #require(queue.rows.first { $0.id == beta })
    queue.selectedContentPieceID = beta
    model.setOpinionRowOrder(.newestFirst)
    expectNoDifference(
      model.sections.first { $0.role == .opinion }?.rows.map(\.id), [beta, alphaNew, alphaOld])
    expectNoDifference(dailyNewsIDs(), [newsZeta, newsAlpha])
    expectNoDifference(
      queue.rows.filter { $0.role == .dailyNews }.map(\.id), [newsZeta, newsAlpha])
    #expect(queue.rows.filter { $0.role == .opinion }.map(\.id) == [beta, alphaNew, alphaOld])
    #expect(queue.selectedContentPieceID == beta)
    #expect(queue.rows.first { $0.id == beta }?.id == beta)
    #expect(queue.rows.drop(while: { $0.id != beta }).dropFirst().first?.id == alphaNew)

    model.setOpinionRowOrder(.byNewsletter)
    #expect(queue.rows.filter { $0.role == .opinion }.map(\.id) == [alphaNew, alphaOld, beta])
    #expect(queue.selectedContentPieceID == beta)

    let openedRow = try #require(queue.rows.first { $0.id == alphaOld })
    let session = TodayQuickLookSessionModel(
      row: openedRow,
      role: .opinion,
      sectionRowIDs: todayOpinion.rows.map(\.id)
    )
    let todayRow = try #require(model.content.rows.first { $0.id == alphaOld })
    await model.clear(todayRow)
    await queue.reload()
    try await model.$content.load()

    let transition = session.reconcile(sections: model.sections, queueRows: queue.rows)
    expectNoDifference(transition, .advance(leaving: alphaOld, to: beta))
    expectNoDifference(session.currentRow.id, beta)
  }

  @Test("Today role sections cap at twenty, expand independently, and fill after a clear")
  func roleSectionExpansion() async throws {
    let personalIDs = (0..<21).map { UUID(7_900 + $0) }
    for (index, id) in personalIDs.enumerated() {
      try await seed(id, treatment: .personal, receivedAt: TimeInterval(9_000 + index))
    }
    let transactionalID = UUID(7_930)
    try await seed(transactionalID, treatment: .transactional, receivedAt: 9_950)

    let model = TodayModel()
    try await model.$content.load()
    let personal = try #require(model.sections.first { $0.role == .forYou })
    let transactional = try #require(model.sections.first { $0.role == .transactional })

    #expect(TodayModel.RoleSection(role: .forYou, rows: Array(personal.rows.prefix(19))).displayedRows.count == 19)
    #expect(TodayModel.RoleSection(role: .forYou, rows: Array(personal.rows.prefix(20))).hiddenCount == 0)
    #expect(personal.displayedRows.count == 20)
    #expect(personal.hiddenCount == 1)
    #expect(transactional.displayedRows.count == 1)
    #expect(transactional.hiddenCount == 0)

    model.expand(.forYou)
    let expanded = try #require(model.sections.first { $0.role == .forYou })
    let stillCollapsed = try #require(model.sections.first { $0.role == .transactional })
    #expect(expanded.displayedRows.count == 21)
    #expect(expanded.hiddenCount == 0)
    #expect(stillCollapsed.displayedRows.count == 1)

    let collapsedModel = TodayModel()
    try await collapsedModel.$content.load()
    let collapsed = try #require(collapsedModel.sections.first { $0.role == .forYou })
    await collapsedModel.clear(try #require(collapsed.rows.first))
    let afterClear = try #require(collapsedModel.sections.first { $0.role == .forYou })
    #expect(afterClear.displayedRows.count == 20)
    #expect(afterClear.hiddenCount == 0)
  }

  @Test("The Feeds door shows only new items and leaves Today's count alone")
  func feedsDoor() {
    let streamID = UUID(7_801)
    let now = Date(timeIntervalSince1970: 20_000)
    let source = ListedFeedsRequest.Source(id: streamID, name: "Travel", publisher: "NYT", newCount: 1)
    let emptySource = ListedFeedsRequest.Source(
      id: UUID(7_804), name: "Books", publisher: "NYT", newCount: 0)
    let secondSource = ListedFeedsRequest.Source(
      id: UUID(7_805), name: "Movies", publisher: "NYT", newCount: 2)
    let opened = ListedFeedsRequest.Item(
      id: UUID(7_802), title: "Opened", creator: nil, canonicalURL: nil,
      listedDate: now.addingTimeInterval(-100), streamID: streamID, streamName: "Travel",
      isOpened: true, description: "")
    let newest = ListedFeedsRequest.Item(
      id: UUID(7_803), title: "Newest headline", creator: nil, canonicalURL: nil,
      listedDate: now, streamID: streamID, streamName: "Travel", isOpened: false,
      description: "")
    let newestOverall = ListedFeedsRequest.Item(
      id: UUID(7_806), title: "Newest overall", creator: nil, canonicalURL: nil,
      listedDate: now.addingTimeInterval(10), streamID: secondSource.id, streamName: "Movies",
      isOpened: false, description: "")
    let anotherMovie = ListedFeedsRequest.Item(
      id: UUID(7_807), title: "Another movie", creator: nil, canonicalURL: nil,
      listedDate: now.addingTimeInterval(-10), streamID: secondSource.id, streamName: "Movies",
      isOpened: false, description: "")
    var feeds = ListedFeedsRequest.Value()
    #expect(TodayModel.FeedsDoor.make(from: feeds) == nil)
    feeds.sources = [source, emptySource, secondSource]
    feeds.items = [opened, newest, newestOverall, anotherMovie]
    feeds.totalNewCount = 3

    let door = TodayModel.FeedsDoor.make(from: feeds)
    #expect(door?.totalCount == 3)
    #expect(door?.sources.map(\.name) == ["Travel", "Movies"])
    #expect(door?.sources.map(\.count) == [1, 2])
    #expect(door?.newestTitle == "Newest overall")
    #expect(door?.newestDate == now.addingTimeInterval(10))

    feeds.items = [opened, ListedFeedsRequest.Item(
      id: newest.id, title: newest.title, creator: nil, canonicalURL: nil,
      listedDate: now, streamID: streamID, streamName: "Travel", isOpened: true,
      description: "")]
    feeds.totalNewCount = 0
    #expect(TodayModel.FeedsDoor.make(from: feeds) == nil)
  }

  @Test("Listed material leaves Today and Process counts unchanged and opening the last item removes the door")
  func listedDoesNotChangeTodayAndOpeningClearsDoor() async throws {
    let streamID = UUID(7_820)
    let pieceID = UUID(7_821)
    let artifactID = UUID(7_822)
    let now = Date(timeIntervalSince1970: 20_000)
    let before = try await database.read { db in
      (try TodayRequest().fetch(db).rows.map(\.id),
       try TodayReadingQueueRequest().fetch(db).rows.map(\.id))
    }
    let stream = Stream(
      id: streamID, name: "Travel", publisher: "NYT", transport: .rss,
      locator: "https://example.com/feed", handling: .listed)
    try await database.write { db in
      try Stream.insert { Stream.Draft(stream) }.execute(db)
      try ContentPiece.insert {
        ContentPiece.Draft(
          id: pieceID, kind: .article, title: "A listed story", publisher: "NYT",
          publishedAt: now, canonicalURL: "https://example.com/story", createdAt: now)
      }.execute(db)
      try Artifact.insert {
        Artifact.Draft(Artifact(
          id: artifactID, streamID: streamID, transport: .rss, acquiredAt: now,
          contentPieceID: pieceID))
      }.execute(db)
    }
    let after = try await database.read { db in
      (try TodayRequest().fetch(db).rows.map(\.id),
       try TodayReadingQueueRequest().fetch(db).rows.map(\.id))
    }
    #expect(after.0 == before.0)
    #expect(after.1 == before.1)

    let feedsModel = ListedFeedsModel(database: database, now: { now })
    try await feedsModel.reload()
    let todayModel = TodayModel(listedFeedsModel: feedsModel)
    #expect(todayModel.feedsDoor?.totalCount == 1)
    try await feedsModel.recordOpened(id: pieceID)
    try await feedsModel.reload()
    #expect(todayModel.feedsDoor == nil)
  }

  @Test("Clear resolves only Cockpit attention and leaves Gmail evidence unchanged")
  func clearIsCockpitOnly() async throws {
    let pieceID = UUID(7_101)
    let artifactID = try await seed(pieceID, treatment: .personal, receivedAt: 1)
    let model = TodayModel()
    try await model.$content.load()
    let row = try #require(model.content.rows.first)
    model.selectedContentPieceID = pieceID
    let evidenceBefore = try await database.read { db in
      try Artifact.find(artifactID).fetchOne(db)
    }

    await model.clear(row)

    #expect(model.content.rows.isEmpty)
    #expect(model.selectedContentPieceID == nil)
    #expect(model.errorMessage == nil)
    let state = try await database.read { db in
      (
        try TodayAttention.find(pieceID).fetchOne(db),
        try Artifact.find(artifactID).fetchOne(db),
        try ContentPiece.find(pieceID).fetchOne(db)
      )
    }
    expectNoDifference(state.0?.clearedAt, Date(timeIntervalSince1970: 10_000))
    expectNoDifference(state.1, evidenceBefore)
    #expect(state.2?.kind == .email)
  }

  @Test("Clear rejects non-Gmail material without changing attention state")
  func clearRejectsNonGmailMaterial() async throws {
    let pieceID = UUID(7_201)
    try await database.write { db in
      try ContentPiece.insert {
        ContentPiece.Draft(
          id: pieceID, kind: .article, title: "Article", publisher: "Publisher", createdAt: .distantPast)
      }.execute(db)
    }

    #expect(throws: TodayAttentionOperations.Failure.self) {
      try database.read { db in
        try TodayAttentionOperations.clear(pieceID, at: .distantPast, in: db)
      }
    }
    let attention = try await database.read { db in try TodayAttention.find(pieceID).fetchOne(db) }
    #expect(attention == nil)
  }

  @Test("Moving a Today sender writes a locator role without changing email treatment")
  func movingSectionPreservesTreatment() async throws {
    let pieceID = UUID(7_401)
    try await seed(
      pieceID, treatment: .newsletter, receivedAt: 9_990,
      publisher: "Ministry of Supply <offers@ministry.example>",
      providerProvenance: "{\"accountID\":\"jon@example.com\",\"messageID\":\"move-test\",\"threadID\":\"thread\",\"senderAddress\":\"offers@ministry.example\",\"toRecipientCount\":1,\"ccRecipientCount\":0}")

    let model = TodayModel()
    try await model.$content.load()
    let row = try #require(model.content.rows.first)
    #expect(row.treatment == .newsletter)

    await model.moveToSection(row.id, to: .wine)

    #expect(model.content.rows.first?.treatment == .newsletter)
    #expect(model.content.rows.first?.role == .wine)
    #expect(model.errorMessage == nil)
    let persisted = try await database.read { db in
      (
        try ContentRoleRoutingRule.find(ContentRoleRoutingRule.id(for: "offers@ministry.example")).fetchOne(db),
        try EmailSenderTreatmentOverride.fetchCount(db)
      )
    }
    #expect(persisted.0?.role == .wine)
    #expect(persisted.1 == 0)
  }

  @Test("Moving a sender into Transactional corrects its existing Today mail")
  func moveSenderIntoTransactional() async throws {
    let pieceID = UUID(7_402)
    try await seed(
      pieceID, treatment: .personal, receivedAt: 9_991,
      publisher: "Maya <maya@example.com>",
      providerProvenance: "{\"accountID\":\"jon@example.com\",\"messageID\":\"transactional-move\",\"threadID\":\"thread\",\"senderAddress\":\"maya@example.com\",\"toRecipientCount\":1,\"ccRecipientCount\":0}")

    let calls = TransactionalCorrectionCallLog()
    try await withDependencies { $0.gmailDispositionClient = calls.client } operation: {
      let model = TodayModel()
      try await model.$content.load()
      let row = try #require(model.content.rows.first)
      #expect(row.role == .forYou)
      #expect(row.treatment == .personal)

      await model.correctSenderAsTransactional(row.id)
      let corrected = try #require(model.content.rows.first { $0.id == pieceID })
      #expect(corrected.role == .transactional)
      #expect(corrected.treatment == .transactional)
      #expect(corrected.isTransactionalCorrection)
      #expect(model.errorMessage == nil)

      await model.removeTransactionalCorrection(for: corrected.senderHeader)
      let restored = try #require(model.content.rows.first { $0.id == pieceID })
      #expect(restored.role == .forYou)
      #expect(restored.treatment == .personal)
      #expect(!restored.isTransactionalCorrection)
    }
    #expect(calls.calls.isEmpty)
  }

  @Test("Detector transactionals cannot be routed or corrected by moveToSection")
  func detectorTransactionalMoveGuard() async throws {
    let pieceID = UUID(7_403)
    _ = try await seed(
      pieceID, treatment: .transactional, receivedAt: 9_992,
      publisher: "Confirmations <confirm@shop.example>",
      providerProvenance: "{\"accountID\":\"jon@example.com\",\"messageID\":\"detected-transactional\",\"threadID\":\"thread\",\"senderAddress\":\"confirm@shop.example\",\"toRecipientCount\":1,\"ccRecipientCount\":0}")
    try await database.write { db in
      _ = try EmailTreatmentOperations.classify(emailContentPieceIDs: [pieceID], in: db)
    }

    let model = TodayModel()
    try await model.$content.load()
    await model.moveToSection(pieceID, to: .wine)
    await model.moveToSection(pieceID, to: .transactional)

    #expect(model.content.rows.first?.treatment == .transactional)
    #expect(model.content.rows.first?.role == .transactional)
    let persisted = try await database.read { db in
      (
        try ContentRoleRoutingRule.find(ContentRoleRoutingRule.id(for: "confirm@shop.example")).fetchOne(db),
        try EmailSenderTreatmentOverride.find(EmailSenderTreatmentOverride.id(for: "confirm@shop.example")).fetchOne(db)
      )
    }
    #expect(persisted.0 == nil)
    #expect(persisted.1 == nil)
  }

  @discardableResult
  private func seed(
    _ pieceID: ContentPiece.ID,
    treatment: EmailTreatment,
    receivedAt: TimeInterval,
    publisher: String = "Sender",
    creator: String? = nil,
    locator: String? = nil,
    summary: String? = nil,
    providerProvenance: String = "{}"
  ) async throws -> Artifact.ID {
    let artifactID = UUID(Int(receivedAt) + 80_000)
    try await database.write { db in
      try ContentPiece.insert {
        ContentPiece.Draft(
          id: pieceID, kind: .email, title: "\(treatment.rawValue) \(receivedAt)",
          creator: creator, publisher: publisher,
          publishedAt: Date(timeIntervalSince1970: receivedAt), summary: summary,
          emailTreatment: treatment, createdAt: .distantPast)
      }.execute(db)
      try Artifact.insert {
        Artifact.Draft(
          id: artifactID, transport: .gmail,
          providerID: "gmail:message:\(pieceID.uuidString)",
          canonicalURL: locator, acquiredAt: Date(timeIntervalSince1970: receivedAt),
          rawSourceText: "Body", providerProvenance: providerProvenance,
          contentPieceID: pieceID)
      }.execute(db)
    }
    return artifactID
  }
}

private final class TransactionalCorrectionCallLog: Sendable {
  private let entries = Mutex<[String]>([])
  var calls: [String] { entries.withLock { $0 } }

  var client: GmailDispositionClient {
    GmailDispositionClient(
      archive: { self.record("archive:\($0)") },
      trash: { self.record("trash:\($0)") },
      reAddInbox: { self.record("reAddInbox:\($0)") },
      untrash: { self.record("untrash:\($0)") }
    )
  }

  private func record(_ call: String) { entries.withLock { $0.append(call) } }
}
