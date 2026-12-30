@testable import CockpitCore
import CustomDump
import Dependencies
import DependenciesTestSupport
import Foundation
import SQLiteData
import Synchronization
import Testing

@Suite(.serialized, .dependencies {
  try $0.bootstrapDatabase()
  $0.date.now = Date(timeIntervalSince1970: 10_000)
  $0.uuid = .incrementing
  $0.gmailDispositionClient = TodayQuickLookDispositionLog().client
  $0.gmailReadStateClient = GmailReadStateClient(markRead: { _ in }, markUnread: { _ in })
})
@MainActor
struct TodayQuickLookSessionModelTests {
  @Dependency(\.defaultDatabase) private var database

  @Test("Preload follows the visible section order and never opens a message")
  func preloadSelectionAndReadOnlyLoad() async throws {
    let first = try await seed("preload-a", treatment: .newsletter, receivedAt: 700_003, locator: "preload-a")
    let middle = try await seed(
      "preload-b", treatment: .newsletter, receivedAt: 700_002, locator: "preload-b", unread: true)
    let last = try await seed("preload-c", treatment: .newsletter, receivedAt: 700_001, locator: "preload-c")
    try await route(["preload-a", "preload-b", "preload-c"], to: .opinion)
    let (today, queue) = try await models()
    func candidate(
      _ id: ContentPiece.ID?, visible: Bool = true, active: Bool = true, offer: Bool = false
    ) -> ContentPiece.ID? {
      TodayQuickLookPreload.candidate(
        todayVisible: visible, appActive: active, reviewingOffer: offer, currentID: id,
        role: .opinion, originalSection: today.sections.first { $0.role == .opinion }?.rows.map(\.id) ?? [],
        sections: today.sections, rows: queue.rows)
    }
    for order in ContentRole.RowOrder.allCases {
      today.$opinionRowOrder.withLock { $0 = order }
      let ids = try #require(today.sections.first { $0.role == .opinion }).rows.map(\.id)
      #expect(Set(ids) == [first, middle, last])
      #expect(candidate(nil) == ids.first)
      #expect(candidate(ids[0]) == ids[1])
      #expect(candidate(ids[1]) == ids[2])
      #expect(candidate(ids[2]) == ids[1])
      #expect(candidate(nil, visible: false) == nil)
      #expect(candidate(nil, active: false) == nil)
      #expect(candidate(nil, offer: true) == nil)
    }
    let tail = TodayReadingQueueRequest.Row(
      id: first, title: "Tail", publisher: "Publisher", role: .opinion,
      arrivedAt: .distantPast, editionEntryID: UUID())
    let tailRows = queue.rows.map { $0.id == first ? tail : $0 }
    #expect(TodayQuickLookPreload.candidate(
      todayVisible: true, appActive: true, reviewingOffer: false, currentID: first, role: .opinion,
      originalSection: [first, middle, last], sections: today.sections, rows: tailRows) == nil)
    let firstRow = try #require(today.sections.first { $0.role == .opinion }?.rows.first)
    #expect(TodayQuickLookPreload.candidate(
      todayVisible: true, appActive: true, reviewingOffer: false, currentID: firstRow.id, role: .opinion,
      originalSection: [firstRow.id], sections: [.init(role: .opinion, rows: [firstRow])],
      rows: queue.rows.filter { $0.id == firstRow.id }) == nil)
    let unreadBefore = try await database.read { db in
      try ArtifactScreenRead.fetchAll(db).first { $0.contentPieceID == middle }?.providerIsUnread
    }
    #expect(unreadBefore == true)
    let before = try await database.read { db in
      (try TodayAttention.all.fetchAll(db).count, try EditionEntry.all.fetchAll(db).count,
        try GmailDispositionLogEntry.all.fetchAll(db).count)
    }
    let calls = Mutex<[String]>([])
    try await withDependencies {
      $0.gmailReadStateClient = GmailReadStateClient(
        markRead: { _ in calls.withLock { $0.append("read") } },
        markUnread: { _ in calls.withLock { $0.append("unread") } })
      $0.gmailDispositionClient = GmailDispositionClient(
        archive: { _ in calls.withLock { $0.append("archive") } },
        trash: { _ in calls.withLock { $0.append("trash") } },
        reAddInbox: { _ in calls.withLock { $0.append("inbox") } },
        untrash: { _ in calls.withLock { $0.append("untrash") } })
    } operation: {
      let held = try await TodayQuickLookPreloadLifecycle.read(middle)
      let missing = try await TodayQuickLookPreloadLifecycle.read(UUID())
      #expect(held != nil)
      #expect(missing == nil)
    }
    #expect(calls.withLock { $0.isEmpty })
    let after = try await database.read { db in
      (try TodayAttention.all.fetchAll(db).count, try EditionEntry.all.fetchAll(db).count,
        try GmailDispositionLogEntry.all.fetchAll(db).count)
    }
    #expect(before.0 == after.0 && before.1 == after.1 && before.2 == after.2)
    let unreadAfter = try await database.read { db in
      try ArtifactScreenRead.fetchAll(db).first { $0.contentPieceID == middle }?.providerIsUnread
    }
    #expect(unreadAfter == unreadBefore)
  }

  @Test("A row without held HTML cannot be loaded ahead")
  func preloadWithoutHTML() async throws {
    let id = try await seed("preload-empty", treatment: .personal, receivedAt: 700_000, rawHTML: nil)
    let request = try await TodayQuickLookPreloadLifecycle.read(id)
    #expect(request == nil)
  }

  @Test("Archive advances, Undo stays, and the refreshed order falls back before closing")
  func archiveUndoAndFreshOrdering() async throws {
    let firstID = try await seed("archive-a", treatment: .personal, receivedAt: 100_003)
    let middleID = try await seed("archive-b", treatment: .personal, receivedAt: 100_002)
    let lastID = try await seed("archive-c", treatment: .personal, receivedAt: 100_001)
    let (today, queue) = try await models()
    let session = try makeSession(role: .forYou, openingID: middleID, today: today, queue: queue)

    _ = try await archive(middleID, in: queue)
    await reload(today: today, queue: queue)
    #expect(session.reconcile(
      sections: today.sections,
      queueRows: queue.rows.filter { $0.id != lastID }
    ) == .waitingForRow(lastID))
    #expect(session.reconcile(sections: today.sections, queueRows: queue.rows)
      == .advance(leaving: middleID, to: lastID))

    await queue.undoLastDisposition()
    await reload(today: today, queue: queue)
    #expect(session.reconcile(sections: today.sections, queueRows: queue.rows) == .stay)
    #expect(today.sections.first { $0.role == .forYou }?.rows.contains { $0.id == middleID } == true)
    #expect(session.currentRow.id == lastID)

    _ = try await archive(lastID, in: queue)
    await reload(today: today, queue: queue)
    #expect(session.reconcile(sections: today.sections, queueRows: queue.rows)
      == .advance(leaving: lastID, to: middleID))

    _ = try await archive(middleID, in: queue)
    await reload(today: today, queue: queue)
    #expect(session.reconcile(sections: today.sections, queueRows: queue.rows)
      == .advance(leaving: nil, to: firstID))

    _ = try await archive(firstID, in: queue)
    await reload(today: today, queue: queue)
    #expect(session.reconcile(sections: today.sections, queueRows: queue.rows) == .close(leaving: firstID))
    #expect(session.close() == nil)
  }

  @Test("Removing the row below refreshes the active section order")
  func refreshesOrderWhileCurrentRowStays() async throws {
    let firstID = try await seed("refresh-a", treatment: .transactional, receivedAt: 150_003)
    let currentID = try await seed("refresh-b", treatment: .transactional, receivedAt: 150_002)
    let removedBelowID = try await seed("refresh-c", treatment: .transactional, receivedAt: 150_001)
    let (today, queue) = try await models()
    let session = try makeSession(role: .transactional, openingID: currentID, today: today, queue: queue)

    let rowBelow = try #require(today.content.rows.first { $0.id == removedBelowID })
    await today.clear(rowBelow)
    await waitForSection([firstID, currentID], role: .transactional, today: today, queue: queue)
    #expect(session.reconcile(sections: today.sections, queueRows: queue.rows) == .stay)

    _ = try await archive(currentID, in: queue)
    await waitForSection([firstID], role: .transactional, today: today, queue: queue)
    #expect(session.reconcile(sections: today.sections, queueRows: queue.rows)
      == .advance(leaving: currentID, to: firstID))
  }

  @Test("Trashing the last row advances above it")
  func trashLastAdvancesAbove() async throws {
    _ = try await seed("trash-a", treatment: .newsletter, receivedAt: 200_003, locator: "quick-trash-a")
    let previousID = try await seed(
      "trash-b", treatment: .newsletter, receivedAt: 200_002, locator: "quick-trash-b")
    let lastID = try await seed("trash-c", treatment: .newsletter, receivedAt: 200_001, locator: "quick-trash-c")
    try await route(["quick-trash-a", "quick-trash-b", "quick-trash-c"], to: .dailyNews)
    let (today, queue) = try await models()
    let session = try makeSession(role: .dailyNews, openingID: lastID, today: today, queue: queue)

    _ = try await trash(lastID, in: queue)
    await reload(today: today, queue: queue)

    #expect(session.reconcile(sections: today.sections, queueRows: queue.rows)
      == .advance(leaving: lastID, to: previousID))
  }

  @Test("Archiving the only row closes the session")
  func archiveOnlyCloses() async throws {
    let onlyID = try await seed("archive-only", treatment: .newsletter, receivedAt: 300_001, locator: "quick-only")
    try await route(["quick-only"], to: .food)
    let (today, queue) = try await models()
    let session = try makeSession(role: .food, openingID: onlyID, today: today, queue: queue)

    _ = try await archive(onlyID, in: queue)
    await reload(today: today, queue: queue)

    #expect(session.reconcile(sections: today.sections, queueRows: queue.rows) == .close(leaving: onlyID))
  }

  @Test("A skipped disposition and Mark as Unread stay; a later Gmail failure keeps the next row")
  func skippedAndFailedActionsStayAtTheirOutcome() async throws {
    let firstID = try await seed("stay-a", treatment: .newsletter, receivedAt: 400_002, locator: "quick-stay-a")
    let currentID = try await seed(
      "stay-b", treatment: .newsletter, receivedAt: 400_001, locator: "quick-stay-b")
    try await route(["quick-stay-a", "quick-stay-b"], to: .wine)
    let (today, queue) = try await models()
    let session = try makeSession(role: .wine, openingID: currentID, today: today, queue: queue)
    let reader = ContentPieceReaderModel(contentPieceID: currentID)
    try await reader.$content.load()
    await reader.markUnread()
    await reload(today: today, queue: queue)
    #expect(session.reconcile(sections: today.sections, queueRows: queue.rows) == .stay)

    let currentRow = try #require(queue.rows.first { $0.id == currentID })
    let skippedRow = TodayReadingQueueRequest.Row(
      id: UUID(), title: currentRow.title, publisher: currentRow.publisher,
      creator: currentRow.creator, summary: currentRow.summary, role: currentRow.role,
      arrivedAt: currentRow.arrivedAt, isGmailSource: false)
    await queue.archive(skippedRow)
    #expect(session.reconcile(sections: today.sections, queueRows: queue.rows) == .stay)

    let failureGate = DispositionFailureGate()
    let failingClient = GmailDispositionClient(
      archive: { _ in
        await failureGate.waitForRelease()
        throw GmailDispositionOperations.Failure.notGmailArtifact
      },
      trash: { _ in throw GmailDispositionOperations.Failure.notGmailArtifact },
      reAddInbox: { _ in throw GmailDispositionOperations.Failure.notGmailArtifact },
      untrash: { _ in throw GmailDispositionOperations.Failure.notGmailArtifact }
    )
    let batch = try await withDependencies {
      $0.gmailDispositionClient = failingClient
    } operation: {
      try await archive(currentID, in: queue)
    }
    await failureGate.waitUntilStarted()
    await reload(today: today, queue: queue)
    #expect(session.reconcile(sections: today.sections, queueRows: queue.rows)
      == .advance(leaving: currentID, to: firstID))
    #expect(session.currentRow.id == firstID)

    await failureGate.release()
    await queue.dispositionQueue.waitForSettlement(batch.id)
    await reload(today: today, queue: queue)
    #expect(session.reconcile(sections: today.sections, queueRows: queue.rows) == .stay)
    #expect(session.currentRow.id == firstID)
    #expect(today.sections.first { $0.role == .wine }?.rows.contains { $0.id == currentID } == true)
    #expect(queue.rows.contains { $0.id == firstID })
  }

  @Test("Move to Section advances in the original Opinion order")
  func moveToSectionUsesOriginalOrder() async throws {
    let alphaID = try await seed(
      "move-alpha", treatment: .newsletter, receivedAt: 500_003,
      creator: "Alpha <alpha@example.com>", locator: "quick-move-alpha")
    let betaID = try await seed(
      "move-beta", treatment: .newsletter, receivedAt: 500_002,
      creator: "Beta <beta@example.com>", locator: "quick-move-beta")
    let charlieID = try await seed(
      "move-charlie", treatment: .newsletter, receivedAt: 500_001,
      creator: "Charlie <charlie@example.com>", locator: "quick-move-charlie")
    try await route(["quick-move-alpha", "quick-move-beta", "quick-move-charlie"], to: .opinion)
    let (today, queue) = try await models()
    let opinion = try #require(today.sections.first { $0.role == .opinion })
    expectNoDifference(opinion.rows.map(\.id), [alphaID, betaID, charlieID])
    let session = try makeSession(role: .opinion, openingID: betaID, today: today, queue: queue)
    let reader = ContentPieceReaderModel(contentPieceID: betaID)
    try await reader.$content.load()
    await reader.loadRoutingResolution()

    await reader.moveToSection(to: .food)
    await queue.reload()
    try await today.$content.load()

    #expect(session.reconcile(sections: today.sections, queueRows: queue.rows)
      == .advance(leaving: betaID, to: charlieID))
  }

  @Test("Leaving an advanced row applies series Trash once, and closing leaves only the current row")
  func seriesTrashLeaveBookkeeping() async throws {
    let firstID = try await seed(
      "series-a", treatment: .newsletter, receivedAt: 600_003,
      locator: "quick-series-a", listID: "quick-series.example.com")
    let middleID = try await seed(
      "series-b", treatment: .newsletter, receivedAt: 600_002,
      locator: "quick-series-b", listID: "quick-series.example.com")
    let lastID = try await seed(
      "series-c", treatment: .newsletter, receivedAt: 600_001,
      locator: "quick-series-c", listID: "quick-series.example.com")
    try await route(["quick-series-a", "quick-series-b", "quick-series-c"], to: .grabBag)
    try await database.write { db in
      try GmailSeriesDispositionOperations.declare(
        seriesKey: "quick-series.example.com", at: .distantPast, in: db)
    }
    let callLog = TodayQuickLookDispositionLog()
    let dispositionQueue = GmailDispositionQueue()
    try await withDependencies {
      $0.gmailDispositionClient = callLog.client
    } operation: {
      let (today, queue) = try await models(dispositionQueue: dispositionQueue)
      let session = try makeSession(role: .grabBag, openingID: middleID, today: today, queue: queue)

      await today.moveToSection(middleID, to: .food)
      await reload(today: today, queue: queue)
      let firstMove = session.reconcile(sections: today.sections, queueRows: queue.rows)
      #expect(firstMove == .advance(leaving: middleID, to: lastID))
      #expect(leavingID(from: firstMove) == middleID)
      #expect(await queue.applySeriesTrashOnQuickLookLeave(middleID))
      #expect(!(await queue.applySeriesTrashOnQuickLookLeave(middleID)))

      await today.moveToSection(lastID, to: .food)
      await reload(today: today, queue: queue)
      let secondMove = session.reconcile(sections: today.sections, queueRows: queue.rows)
      #expect(secondMove == .advance(leaving: lastID, to: firstID))
      #expect(await queue.applySeriesTrashOnQuickLookLeave(lastID))
      #expect(!(await queue.applySeriesTrashOnQuickLookLeave(lastID)))

      let closingLeave = session.close()
      #expect(closingLeave == firstID)
      #expect(await queue.applySeriesTrashOnQuickLookLeave(firstID))
      #expect(session.close() == nil)
    }
    expectNoDifference(callLog.calls, [
      "trash:series-b", "trash:series-c", "trash:series-a",
    ])
  }

  @Test("Tail rows never advance and closing reports one leave")
  func tailDoesNotAdvance() {
    let id = UUID(93_001)
    let row = TodayReadingQueueRequest.Row(
      id: id, title: "Tail", publisher: "Publisher", role: .forYou,
      arrivedAt: .distantPast, editionEntryID: UUID(93_002))
    let session = TodayQuickLookSessionModel(row: row, role: .forYou, sectionRowIDs: [id])

    #expect(session.reconcile(sections: [], queueRows: []) == .stay)
    #expect(session.currentRow.id == id)
    #expect(session.close() == id)
    #expect(session.close() == nil)
  }

  private func models(
    dispositionQueue: GmailDispositionQueue = GmailDispositionQueue()
  ) async throws -> (TodayModel, TodayReadingQueueModel) {
    let today = TodayModel(dispositionQueue: dispositionQueue)
    let queue = TodayReadingQueueModel(dispositionQueue: dispositionQueue)
    try await today.$content.load()
    try await queue.$content.load()
    return (today, queue)
  }

  private func makeSession(
    role: ContentRole,
    openingID: ContentPiece.ID,
    today: TodayModel,
    queue: TodayReadingQueueModel
  ) throws -> TodayQuickLookSessionModel {
    let section = try #require(today.sections.first { $0.role == role })
    let row = try #require(queue.rows.first { $0.id == openingID })
    return TodayQuickLookSessionModel(
      row: row,
      role: role,
      sectionRowIDs: section.rows.map(\.id)
    )
  }

  private func archive(_ id: ContentPiece.ID, in queue: TodayReadingQueueModel) async throws -> GmailDispositionQueue.Batch {
    guard let row = queue.rows.first(where: { $0.id == id }) else { throw TestError.missingRow }
    await queue.archive(row)
    guard let batchID = queue.lastDisposition?.batchID,
      let batch = queue.dispositionQueue.batches.first(where: { $0.id == batchID })
    else { throw TestError.missingBatch }
    return batch
  }

  private func trash(_ id: ContentPiece.ID, in queue: TodayReadingQueueModel) async throws -> GmailDispositionQueue.Batch {
    guard let row = queue.rows.first(where: { $0.id == id }) else { throw TestError.missingRow }
    await queue.trash(row)
    guard let batchID = queue.lastDisposition?.batchID,
      let batch = queue.dispositionQueue.batches.first(where: { $0.id == batchID })
    else { throw TestError.missingBatch }
    return batch
  }

  private func waitForSection(
    _ ids: [ContentPiece.ID], role: ContentRole, today: TodayModel, queue: TodayReadingQueueModel
  ) async {
    for _ in 0..<30 {
      await reload(today: today, queue: queue)
      let section = today.sections.first { $0.role == role }?.rows.map(\.id)
      if section == ids, ids.allSatisfy({ id in queue.rows.contains { $0.id == id } }) { return }
      await Task.yield()
    }
  }

  private func reload(today: TodayModel, queue: TodayReadingQueueModel) async {
    try? await today.$content.load()
    await queue.reload()
  }

  @discardableResult
  private func seed(
    _ suffix: String,
    treatment: EmailTreatment,
    receivedAt: TimeInterval,
    creator: String? = nil,
    locator: String? = nil,
    listID: String? = nil,
    rawHTML: String? = "Readable body.",
    unread: Bool? = nil
  ) async throws -> ContentPiece.ID {
    let pieceID = UUID()
    let provenance = QuickLookGmailProvenance(
      accountID: "jon@example.com", messageID: suffix, threadID: "thread-\(suffix)",
      rfcMessageID: nil, listUnsubscribe: listID == nil ? nil : "<https://example.com/unsubscribe>",
      listID: listID, precedence: listID == nil ? nil : "bulk",
      senderAddress: creator ?? "sender@example.com", sendingDomain: "example.com",
      dkimDomain: "example.com", toRecipientCount: listID == nil ? 1 : 3, ccRecipientCount: 0)
    let provenanceJSON = String(data: try JSONEncoder().encode(provenance), encoding: .utf8)
    try await database.write { db in
      try ContentPiece.insert {
        ContentPiece.Draft(
          id: pieceID, kind: .email, title: "Subject \(suffix)",
          creator: creator ?? "Sender <sender@example.com>", publisher: creator ?? "Sender",
          publishedAt: Date(timeIntervalSince1970: receivedAt), emailTreatment: treatment,
          createdAt: .distantPast)
      }.execute(db)
      try Artifact.insert {
        Artifact.Draft(
          id: UUID(), transport: .gmail, providerID: "gmail:jon@example.com:message:\(suffix)",
          canonicalURL: locator, acquiredAt: Date(timeIntervalSince1970: receivedAt),
          rawSourceText: rawHTML, providerProvenance: provenanceJSON, providerIsUnread: unread, contentPieceID: pieceID)
      }.execute(db)
    }
    return pieceID
  }

  private func route(_ locators: [String], to role: ContentRole) async throws {
    try await database.write { db in
      for locator in locators {
        try StreamOperations.saveRoutingRule(
          ContentRoleRoutingRule(locator: locator, role: role), in: db)
      }
    }
  }

  private func leavingID(from result: TodayQuickLookSessionModel.Reconciliation) -> ContentPiece.ID? {
    guard case let .advance(leaving, _) = result else { return nil }
    return leaving
  }

  private enum TestError: Error {
    case missingRow
    case missingBatch
  }
}

private final class TodayQuickLookDispositionLog: Sendable {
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

private struct QuickLookGmailProvenance: Encodable {
  let accountID: String
  let messageID: String
  let threadID: String
  let rfcMessageID: String?
  let listUnsubscribe: String?
  let listID: String?
  let precedence: String?
  let senderAddress: String?
  let sendingDomain: String?
  let dkimDomain: String?
  let toRecipientCount: Int
  let ccRecipientCount: Int
}

private actor DispositionFailureGate {
  private var isStarted = false
  private var startContinuation: CheckedContinuation<Void, Never>?
  private var releaseContinuation: CheckedContinuation<Void, Never>?

  func waitForRelease() async {
    isStarted = true
    startContinuation?.resume()
    startContinuation = nil
    await withCheckedContinuation { releaseContinuation = $0 }
  }

  func waitUntilStarted() async {
    guard !isStarted else { return }
    await withCheckedContinuation { startContinuation = $0 }
  }

  func release() {
    releaseContinuation?.resume()
    releaseContinuation = nil
  }
}
