@testable import CockpitCore
import Dependencies
import DependenciesTestSupport
import Foundation
import SQLiteData
import Synchronization
import Testing

@Suite(.serialized, .dependencies {
  $0.uuid = UUIDGenerator { UUID() }
  $0.date.now = t0
})
struct GmailAnswerRecoveryTests {
  @Test func requestFailureDistinguishesMissingAnswers() {
    for code: URLError.Code in [.networkConnectionLost, .timedOut, .cancelled, .badServerResponse, .cannotParseResponse] {
      #expect(GmailRequestFailure.mayHaveReachedGmail(URLError(code)))
      #expect(!GmailRequestFailure.mayHaveReachedGmail(GmailTokenFailure(URLError(code))))
    }
    for code: URLError.Code in [.notConnectedToInternet, .cannotFindHost, .secureConnectionFailed] {
      #expect(!GmailRequestFailure.mayHaveReachedGmail(URLError(code)))
    }
    #expect(!GmailRequestFailure.mayHaveReachedGmail(CancellationError()))
    #expect(!GmailRequestFailure.mayHaveReachedGmail(GmailDispositionError(status: 404, reason: nil, message: nil)))
    #expect(GmailRequestFailure.mayHaveReachedGmail(GmailDispositionError(status: 503, reason: nil, message: nil)))
    #expect(GmailRequestFailure.mayHaveReachedGmail(GmailDispositionError.noResponse))
  }

  @Test func successAndDefiniteFailureRemoveAttempts() async throws {
    let device = try HuntDevice()
    let first = try await device.seedMailbox("one")
    let second = try await device.seedMailbox("two")
    let calls = HuntCalls()
    var client = calls.client
    client.archive = { _ in throw GmailDispositionError(status: 400, reason: nil, message: nil) }
    let service = GmailDispositionService(client: client, now: { t0 })
    let entry = try #require(try await service.apply(.trash, toContentPieceID: first, in: device.database))
    do {
      _ = try await service.apply(.archive, toContentPieceID: second, in: device.database)
      Issue.record("Expected a rejected request")
    } catch {}
    let counts = try await device.database.read { db in
      (try GmailDispositionAttempt.all.fetchCount(db), try GmailDispositionLogEntry.all.fetchAll(db))
    }
    #expect(counts.0 == 0)
    #expect(counts.1 == [entry])
  }

  @Test func syncDuringRequestRecordsOnlyOneEntry() async throws {
    let device = try HuntDevice()
    let mail = try await device.seedMailbox("one")
    var client = HuntCalls().client
    client.archive = { _ in try await device.deltaSync(to: "h2", departed: ["one"]) }
    let entry = try #require(try await GmailDispositionService(client: client)
      .apply(.archive, toContentPieceID: mail, in: device.database))
    let entries = try await device.database.read { try GmailDispositionLogEntry.all.fetchAll($0) }
    #expect(entries == [entry])
    try await GmailDispositionService(client: HuntCalls().client).undo(entry, in: device.database)
    #expect(try await device.isInToday(mail))
  }

  @Test func abandonedAttemptExpiresWithoutHidingTheMessage() async throws {
    let device = try HuntDevice()
    let mail = try await device.seedMailbox("one")
    let providerID = GmailInboxIngestor.stableProviderID(accountID: "someone@example.com", messageID: "one")
    try await device.database.write { db in
      try GmailDispositionAttempt.insert {
        GmailDispositionAttempt.Draft(GmailDispositionAttempt(
          providerID: providerID, id: UUID(), operation: .archive, attemptedAt: t0))
      }.execute(db)
    }
    #expect(try await device.isInToday(mail))
    try await GmailInboxIngestor.advanceCursorIfClean(
      snapshot: GmailInboxSnapshot(accountID: "someone@example.com", historyID: "h2", messages: []),
      failures: [], at: t0.addingTimeInterval(601), readStateRefreshCompletedAt: nil,
      promotionsSince: t0, clearExpiredAttempts: true, database: device.database)
    let counts = try await device.database.read { db in
      (try GmailDispositionAttempt.all.fetchCount(db), try GmailDispositionLogEntry.all.fetchCount(db))
    }
    #expect(counts.0 == 0 && counts.1 == 0)
    #expect(try await device.isInToday(mail))
    try await device.deltaSync(to: "h3", departed: ["one"])
    let cleared = try await device.database.read { try TodayAttention.find(mail).fetchOne($0) }
    #expect(cleared != nil)
  }

  @Test @MainActor func replyChecksSentAndArchivesOnlyAfterConfirmation() async throws {
    let device = try HuntDevice()
    let mail = try await device.seedMailbox("one")
    let reads = Mutex(0)
    let sends = Mutex(0)
    let archives = Mutex(0)
    let client = GmailReplyClient(
      replyHeaders: { _ in Self.headers },
      sentMessageIDs: { _ in
        let count = reads.withLock { $0 += 1; return $0 }
        return count >= 3 ? ["old", "new"] : ["old"]
      },
      send: { _, _ in sends.withLock { $0 += 1 }; throw URLError(.timedOut) })
    let model = withDependencies {
      $0.defaultDatabase = device.database
      $0.gmailReplyClient = client
    } operation: { ReaderReplyModel(contentPieceID: mail) }
    await model.load()
    model.body = "Hello"
    await model.send(thenArchive: true) { archives.withLock { $0 += 1 } }
    #expect(model.phase == .unconfirmed)
    #expect(!model.canSend && archives.withLock { $0 } == 0)
    await model.checkAgain()
    #expect(model.phase == .sent)
    #expect(sends.withLock { $0 } == 1 && archives.withLock { $0 } == 1)
  }

  @Test @MainActor func sendAgainIsExplicitAndDefiniteFailureAllowsEditing() async throws {
    let device = try HuntDevice()
    let mail = try await device.seedMailbox("one")
    let sends = Mutex(0)
    let client = GmailReplyClient(
      replyHeaders: { _ in Self.headers }, sentMessageIDs: { _ in [] },
      send: { _, _ in
        let count = sends.withLock { $0 += 1; return $0 }
        if count == 1 { throw URLError(.networkConnectionLost) }
        if count == 2 { throw URLError(.notConnectedToInternet) }
      })
    let model = withDependencies {
      $0.defaultDatabase = device.database
      $0.gmailReplyClient = client
    } operation: { ReaderReplyModel(contentPieceID: mail) }
    await model.load()
    model.body = "Keep me"
    await model.send(thenArchive: false)
    #expect(model.phase == .unconfirmed && !model.canSend)
    await model.sendAgain()
    #expect(model.phase == .editing && model.canSend && model.body == "Keep me")
    await model.send(thenArchive: false)
    #expect(model.phase == .sent && sends.withLock { $0 } == 3)
  }

  @Test @MainActor func backgroundClientSurroundsBatchUndoAndReply() async throws {
    let device = try HuntDevice()
    let mail = try await device.seedMailbox("one")
    let events = Mutex<[String]>([])
    let background = BackgroundTimeClient { name, work in
      events.withLock { $0.append(name) }
      await work()
      events.withLock { $0.append("ended") }
    }
    let queue = withDependencies {
      $0.defaultDatabase = device.database
      $0.gmailDispositionClient = HuntCalls().client
      $0.backgroundTime = background
    } operation: { GmailDispositionQueue() }
    let batch = try #require(queue.submit(.trash, contentPieceIDs: [mail]))
    await queue.waitForSettlement(batch)
    await queue.undo(batch)
    let model = withDependencies {
      $0.defaultDatabase = device.database
      $0.backgroundTime = background
      $0.gmailReplyClient = GmailReplyClient(replyHeaders: { _ in Self.headers }, send: { _, _ in })
    } operation: { ReaderReplyModel(contentPieceID: mail) }
    await model.load()
    model.body = "Hello"
    await model.send(thenArchive: false)
    #expect(events.withLock { $0 } == [
      "Gmail disposition", "ended", "Undo Gmail disposition", "ended", "Send reply", "ended",
    ])
    #expect(model.didSend)
    #expect(try await device.isInToday(mail))
  }

  private static let headers = GmailReplyHeaders(
    from: "pat@example.com", replyTo: nil, subject: "Hi", messageID: "<1@example.com>", references: nil)
}
