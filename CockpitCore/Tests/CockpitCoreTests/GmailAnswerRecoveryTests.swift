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
    #expect(GmailRequestFailure.mayHaveReachedGmail(GmailUncertainFailure(underlying: URLError(.notConnectedToInternet))))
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
    let client = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse },
      inboxChangeSet: { account, _, _ in
        GmailInboxChangeSet(accountID: account, historyID: "h2", pageCount: 1, changes: [], departedMessageIDs: [])
      })
    _ = try await GmailInboxIngestor(client: client, now: { t0.addingTimeInterval(601) }).ingest(into: device.database)
    let counts = try await device.database.read { db in
      (try GmailDispositionAttempt.all.fetchCount(db), try GmailDispositionLogEntry.all.fetchCount(db))
    }
    #expect(counts.0 == 0 && counts.1 == 0)
    #expect(try await device.isInToday(mail))
    try await device.deltaSync(to: "h3", departed: ["one"])
    let cleared = try await device.database.read { try TodayAttention.find(mail).fetchOne($0) }
    #expect(cleared != nil)
  }

  @Test @MainActor func recoveredArchiveCanBeUndoneFromItsBatch() async throws {
    let device = try HuntDevice()
    let mail = try await device.seedMailbox("one")
    var client = HuntCalls().client
    client.archive = { _ in throw URLError(.timedOut) }
    let restores = Mutex(0)
    client.reAddInbox = { _ in restores.withLock { $0 += 1 } }
    let queue = withDependencies {
      $0.defaultDatabase = device.database
      $0.gmailDispositionClient = client
      $0.date.now = t0
    } operation: { GmailDispositionQueue() }
    let batch = try #require(queue.submit(.archive, contentPieceIDs: [mail]))
    await queue.waitForSettlement(batch)
    try await device.deltaSync(to: "h2", departed: ["one"])
    #expect(queue.batches.first?.canUndo == true)
    await queue.undo(batch)
    #expect(restores.withLock { $0 } == 1)
    #expect(try await device.isInToday(mail))
  }

  @Test func resyncRecoversAttemptOutsideTodayEvenWithAnOlderLog() async throws {
    let device = try HuntDevice()
    let mail = try await device.seedMailbox("one")
    let service = GmailDispositionService(client: HuntCalls().client, now: { t0 })
    _ = try await service.apply(.archive, toContentPieceID: mail, in: device.database)
    let providerID = GmailInboxIngestor.stableProviderID(accountID: "someone@example.com", messageID: "one")
    try await device.database.write { db in
      try TodayAttentionOperations.clear(mail, at: t0, in: db)
      try GmailDispositionAttempt.insert {
        GmailDispositionAttempt.Draft(GmailDispositionAttempt(
          providerID: providerID, id: UUID(), operation: .trash, attemptedAt: t0))
      }.execute(db)
    }
    let client = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse },
      inboxChangeSet: { _, _, _ in throw GmailInboxHistoryError.expiredCursor },
      inboxResync: { account, _ in
        GmailInboxChangeSet(accountID: account, historyID: "h2", pageCount: 1, changes: [])
      },
      readLabels: { _ in GmailInboxLabels(isUnread: false, isInInbox: false) })
    _ = try await GmailInboxIngestor(client: client, now: { t0 }).ingest(into: device.database)
    let entries = try await device.database.read { try GmailDispositionLogEntry.all.fetchAll($0) }
    #expect(Set(entries.map(\.operation)) == [.archive, .trash])
    #expect(try await device.database.read { try GmailDispositionAttempt.all.fetchCount($0) } == 0)
  }

  @Test @MainActor func missingBaselineStillChecksThreadAgain() async throws {
    let device = try HuntDevice()
    let mail = try await device.seedMailbox("one")
    let reads = Mutex(0)
    let client = GmailReplyClient(
      replyHeaders: { _ in Self.headers },
      sentMessageIDs: { _ in reads.withLock { $0 += 1 }; throw URLError(.notConnectedToInternet) },
      send: { _, _ in throw URLError(.timedOut) })
    let model = withDependencies {
      $0.defaultDatabase = device.database
      $0.gmailReplyClient = client
    } operation: { ReaderReplyModel(contentPieceID: mail) }
    await model.load()
    model.body = "Hello"
    await model.send(thenArchive: false)
    await model.checkAgain()
    #expect(reads.withLock { $0 } == 3)
    #expect(model.phase == .unconfirmed)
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
    let active = Mutex(false)
    let expired = Mutex(false)
    let background = BackgroundTimeClient { name, work in
      events.withLock { $0.append(name) }
      active.withLock { $0 = true }
      await work()
      active.withLock { $0 = false }
      events.withLock { $0.append("ended") }
    }
    let queue = withDependencies {
      $0.defaultDatabase = device.database
      var client = HuntCalls().client
      client.trash = { _ in
        #expect(active.withLock { $0 })
        // Simulate the system ending its background allowance while the request is suspended.
        expired.withLock { $0 = true }
        await Task.yield()
        #expect(expired.withLock { $0 } && !Task.isCancelled)
      }
      client.untrash = { _ in #expect(active.withLock { $0 }) }
      $0.gmailDispositionClient = client
      $0.backgroundTime = background
    } operation: { GmailDispositionQueue() }
    let batch = try #require(queue.submit(.trash, contentPieceIDs: [mail]))
    await queue.waitForSettlement(batch)
    await queue.undo(batch)
    let model = withDependencies {
      $0.defaultDatabase = device.database
      $0.backgroundTime = background
      $0.gmailReplyClient = GmailReplyClient(replyHeaders: { _ in Self.headers }, send: { _, _ in
        #expect(active.withLock { $0 })
      })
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
