@testable import CockpitCore
import CustomDump
import Dependencies
import DependenciesTestSupport
import Foundation
import SQLiteData
import Synchronization
import Testing

@Suite(
  .serialized,
  .dependencies {
    $0.uuid = .incrementing
    try $0.bootstrapDatabase()
  }
)
struct GmailIngestionTests {
  @Test("Mail write batches cap commits at ten messages")
  func mailWriteBatchesAreCapped() {
    let writes = (0..<25).map { index in
      GmailDeltaReadResult(
        message: nil, labels: nil, artifactID: nil,
        change: GmailInboxChange(id: "message-\(index)", category: .primary), departed: false,
        failure: nil, isFullRead: false, readingSeconds: 0)
    }
    let batches = GmailInboxIngestor.writeBatches(writes)
    #expect(batches.map(\.count) == [10, 10, 5])
    #expect(batches.flatMap { $0 }.count == writes.count)
  }

  @Test("Delta batches of 10, 10, and 5 keep the first 20 when the last write is cancelled")
  func cancelledThirdMailWriteBatchKeepsFirstTwenty() async throws {
    try await seedCursor()
    let readGate = DeltaReadGate()
    let allReadsStarted = DeltaReadCountSignal(expected: 25)
    let allReadsReturned = DeltaReadCountSignal(expected: 25)
    let writerReady = DeltaWriteSignal()
    let releaseWriter = DispatchSemaphore(value: 0)
    let secondCommitReturned = DeltaWriteSignal()
    let thirdCommitCalled = DeltaWriteSignal()
    let resumeAfterSecond = DispatchSemaphore(value: 0)
    let writeClockCalls = Mutex(0)
    let changes = GmailInboxChangeSet(
      accountID: "jon@example.com", historyID: "batch-cancel-h2", pageCount: 1,
      changes: (1...25).map { GmailInboxChange(id: "batch-\($0)", category: .primary) })
    let client = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse }, inboxChangeSet: { _, _, _ in changes },
      readMessage: { id, category in
        await allReadsStarted.signal()
        await readGate.pause()
        await allReadsReturned.signal()
        return Self.simpleMessage(id: id, threadID: "thread-\(id)", subject: id, category: category)
      }, readLabels: { _ in GmailInboxLabels(isUnread: false) })
    let task = Task {
      let ingestor = GmailInboxIngestor(
        client: client,
        writeClock: {
          let call = writeClockCalls.withLock { value -> Int in
            value += 1
            return value
          }
          if call == 8 {
            Task { await secondCommitReturned.signal() }
            resumeAfterSecond.wait()
          } else if call == 9 {
            Task { await thirdCommitCalled.signal() }
          }
          return Double(call)
        }
      )
      var initialProgress = GmailInboxProgress()
      initialProgress.changesSeen = changes.changes.count
      return await ingestor.processDeltaChanges(
        changes, held: [:], initialProgress: initialProgress,
        acquiredAt: Date(timeIntervalSince1970: 1_700_000_100), database: database,
        readLimit: 25, waitForReadPumpBeforeProcessing: true)
    }

    await allReadsStarted.wait()
    await readGate.release()
    await allReadsReturned.wait()
    await secondCommitReturned.wait()
    let heldWriter = Task {
      try await database.write { _ in
        Task { await writerReady.signal() }
        releaseWriter.wait()
      }
    }
    await writerReady.wait()
    resumeAfterSecond.signal()
    await thirdCommitCalled.wait()
    task.cancel()
    releaseWriter.signal()
    _ = try await heldWriter.value
    let batch = await task.value

    let saved = try await database.read { db in
      (try GmailSyncState.all.fetchAll(db).first?.historyID,
       try ContentPiece.where { $0.title.like("batch-%") }.fetchCount(db))
    }
    #expect(writeClockCalls.withLock { $0 } == 10)
    #expect(saved.0 == "cursor-old")
    #expect(saved.1 == 20)
    #expect(batch.progress.messagesWritten == 20)
    #expect(batch.progress.writeBreakdown?.commits == 2)
    #expect(batch.progress.writeBreakdown?.rolledBack == 1)
    #expect(batch.progress.writeBreakdown?.rolledBackMessages == 5)
  }
  @Dependency(\.defaultDatabase) private var database
  private func seedCursor(_ messages: [GmailInboxMessage] = []) async throws {
    let cursorTestDate = Date(timeIntervalSince1970: 1_700_000_000)
    let snapshot = GmailInboxSnapshot(accountID: "jon@example.com", historyID: "cursor-old", messages: messages)
    _ = try await GmailInboxIngestor(
      client: GmailInboxClient(currentInbox: { snapshot }), now: { cursorTestDate }
    ).ingest(into: database)
  }

  @Test("Inbox messages become one provider Artifact and derived email ContentPiece")
  func inboxMessageUsesExistingPersistenceSpine() async throws {
    let snapshot = sampleSnapshot
    let ingestor = GmailInboxIngestor(
      client: GmailInboxClient(currentInbox: { snapshot }),
      identityNamespace: UUID(uuidString: "6ba7b810-9dad-11d1-80b4-00c04fd430c8")!,
      now: { Date(timeIntervalSince1970: 1) }
    )

    let first = try await ingestor.ingest(into: database)
    let second = try await ingestor.ingest(into: database)

    expectNoDifference(first.messageCount, 1)
    expectNoDifference(first.pageCount, 2)
    expectNoDifference(first.historyID, "history-7")
    expectNoDifference(second.contentPieces, [])
    let expectedProviderID = "gmail:jon@example.com:message:message-1"
    let expectedID = ContentIdentity.derive(
      for: ContentIdentityInput(providerStableID: expectedProviderID, title: "Inbox dispatch", publisher: "Dispatch <letters@example.com>"),
      namespace: UUID(uuidString: "6ba7b810-9dad-11d1-80b4-00c04fd430c8")!
    )
    expectNoDifference(first.contentPieces.first?.id, expectedID)

    try await database.read { db in
      let persistedPiece = try ContentPiece.find(expectedID).fetchOne(db)
      let piece = try #require(persistedPiece)
      expectNoDifference(piece.kind, .email)
      // The raw From header is what identity saw and what stays stored; only display changes.
      expectNoDifference(piece.publisher, "Dispatch <letters@example.com>")
      let listed = try ContentPieceListRequest().fetch(db).rows.first { $0.id == expectedID }
      expectNoDifference(listed?.publisher, "Dispatch <letters@example.com>")
      expectNoDifference(listed?.publisherName, "Dispatch")
      expectNoDifference(piece.emailTreatment, .newsletter)
      expectNoDifference(piece.bodyCompleteness, .full)
      expectNoDifference(try NormalizedTextOperations.text(for: piece.id, in: db), "A readable email body.")
      let artifacts = try Artifact.where { $0.contentPieceID.eq(piece.id) }.fetchAll(db)
      expectNoDifference(artifacts.count, 1)
      let artifact = try #require(artifacts.first)
      expectNoDifference(artifact.id == piece.id, false)
      expectNoDifference(artifact.transport, .gmail)
      expectNoDifference(artifact.providerID, expectedProviderID)
      expectNoDifference(artifact.rawSourceText, "<p>A readable <strong>email</strong> body.</p>")
      let provenance = try JSONDecoder().decode(
        GmailArtifactProvenance.self, from: try #require(artifact.providerProvenance?.data(using: .utf8))
      )
      expectNoDifference(provenance.accountID, "jon@example.com")
      expectNoDifference(provenance.messageID, "message-1")
      expectNoDifference(provenance.threadID, "thread-1")
      expectNoDifference(provenance.inboxCategory, .primary)
      expectNoDifference(provenance.rfcMessageID, "<rfc-1@example.com>")
      expectNoDifference(provenance.listUnsubscribe, "<https://example.com/unsubscribe>")
      expectNoDifference(provenance.listID, "Letters <letters.example.com>")
      expectNoDifference(provenance.precedence, "bulk")
      expectNoDifference(provenance.sendingDomain, "example.com")
      expectNoDifference(provenance.dkimDomain, "example.com")
      expectNoDifference(provenance.toRecipientCount, 2)
      expectNoDifference(provenance.ccRecipientCount, 1)
    }
  }

  @Test("Known delta messages get labels only and leave their ContentPiece untouched")
  func knownDeltaUsesLabelsOnly() async throws {
    let initial = Self.message(id: "known-delta", unread: true)
    let first = try await GmailInboxIngestor(
      client: GmailInboxClient(currentInbox: {
        GmailInboxSnapshot(accountID: "jon@example.com", historyID: "known-h1", messages: [initial])
      })
    ).ingest(into: database)
    let pieceID = try #require(first.contentPieces.first?.id)
    let before = try await database.read { db in
      let maybePiece = try ContentPiece.find(pieceID).fetchOne(db)
      let piece = try #require(maybePiece)
      let maybeArtifact = try Artifact.where { $0.contentPieceID.eq(pieceID) }.fetchOne(db)
      let artifact = try #require(maybeArtifact)
      return (piece, artifact, try NormalizedTextOperations.text(for: pieceID, in: db))
    }
    let fullReads = Mutex(0)
    let labelReads = Mutex(0)
    let client = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse },
      inboxChangeSet: { _, _, _ in
        GmailInboxChangeSet(accountID: "jon@example.com", historyID: "known-h2", pageCount: 1,
                            changes: [GmailInboxChange(id: "known-delta", category: .promotions)])
      },
      readMessage: { _, _ in fullReads.withLock { $0 += 1 }; return initial },
      readLabels: { _ in labelReads.withLock { $0 += 1 }; return GmailInboxLabels(isUnread: false) }
    )

    let report = try await GmailInboxIngestor(client: client).ingest(into: database)

    #expect(report.contentPieces.isEmpty)
    #expect(report.progress.fullReads == 0)
    #expect(report.progress.labelsOnlyReads == 1)
    #expect(report.progress.messagesWritten == 1)
    #expect(fullReads.withLock { $0 } == 0)
    #expect(labelReads.withLock { $0 } == 1)
    let after = try await database.read { db in
      let maybePiece = try ContentPiece.find(pieceID).fetchOne(db)
      let piece = try #require(maybePiece)
      let maybeArtifact = try Artifact.find(before.1.id).fetchOne(db)
      let artifact = try #require(maybeArtifact)
      let provenance = try JSONDecoder().decode(
        GmailArtifactProvenance.self, from: try #require(artifact.providerProvenance?.data(using: .utf8)))
      return (piece, artifact, provenance, try NormalizedTextOperations.text(for: pieceID, in: db))
    }
    #expect(after.0 == before.0)
    #expect(after.3 == before.2)
    #expect(after.1.providerIsUnread == false)
    #expect(after.2.inboxCategory == .promotions)
  }

  @Test("Delta reads continue while a commit waits, then batch reads already landed")
  func deltaReadsContinueDuringCommit() async throws {
    try await seedCursor()
    let databaseWriterReady = DeltaWriteSignal()
    let releaseDatabaseWriter = DispatchSemaphore(value: 0)
    let heldWriter = Task {
      try await database.write { _ in
        Task { await databaseWriterReady.signal() }
        releaseDatabaseWriter.wait()
      }
    }
    await databaseWriterReady.wait()
    let otherReads = DeltaReadGate()
    let allReads = DeltaReadCountSignal(expected: 6)
    let writeCalled = DeltaWriteSignal()
    let writeCounts = Mutex<[Int]>([])
    let firstWrite = Mutex(true)
    let clockTicks = Mutex(0)
    let changes = GmailInboxChangeSet(
      accountID: "jon@example.com", historyID: "batch-h2", pageCount: 1,
      changes: (1...6).map { GmailInboxChange(id: "batch-\($0)", category: .primary) })
    let client = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse },
      inboxChangeSet: { _, _, _ in changes },
      readMessage: { id, category in
        if id != "batch-6" { await otherReads.pause() }
        await allReads.signal()
        return Self.simpleMessage(id: id, threadID: "thread-\(id)", subject: id, category: category)
      },
      readLabels: { _ in GmailInboxLabels(isUnread: false) })

    let ingestor = GmailInboxIngestor(client: client, progress: { value in
      writeCounts.withLock { $0.append(value.messagesWritten) }
    }, writeClock: {
      if firstWrite.withLock({ value in defer { value = false }; return value }) {
        Task { await writeCalled.signal() }
      }
      return clockTicks.withLock { value in value += 1; return Double(value) }
    })
    let ingestTask = Task { try await ingestor.ingest(into: database) }
    await writeCalled.wait()
    await otherReads.release()
    await allReads.wait()
    releaseDatabaseWriter.signal()
    _ = try await heldWriter.value
    let report = try await ingestTask.value

    #expect(report.progress.fullReads == 6)
    #expect(report.progress.writeBreakdown?.commits == 2)
    #expect(report.progress.messagesWritten == 6)
    #expect(writeCounts.withLock { $0 } == [0, 1, 6])
    let breakdown = try #require(report.progress.writeBreakdown)
    #expect(breakdown.writeWaitSeconds == 2)
    #expect(breakdown.writeWorkSeconds == 2)
    #expect(breakdown.writeReturnSeconds == 2)
  }

  @Test("A message write failure is isolated to its savepoint and holds the cursor")
  func deltaBatchIsolatesWriteFailure() async throws {
    try await seedCursor()
    try await database.write { db in
      try db.execute(sql: """
        CREATE TRIGGER fail_bad_content_piece BEFORE INSERT ON "contentPieces"
        WHEN NEW.title = 'Bad'
        BEGIN SELECT RAISE(ABORT, 'test-only message failure'); END
        """)
    }
    let changes = GmailInboxChangeSet(accountID: "jon@example.com", historyID: "isolation-h2", pageCount: 1,
      changes: ["good-1", "bad", "good-2"].map { GmailInboxChange(id: $0, category: .primary) })
    let client = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse }, inboxChangeSet: { _, _, _ in changes },
      readMessage: { id, category in
        Self.simpleMessage(id: id, threadID: "thread-\(id)", subject: id == "bad" ? "Bad" : id,
          category: category)
      }, readLabels: { _ in GmailInboxLabels(isUnread: false) })

    let report = try await GmailInboxIngestor(client: client).ingest(into: database)

    #expect(report.progress.messagesWritten == 2)
    #expect(report.progress.failures == 1)
    #expect(report.failures.map(\.messageID) == ["bad"])
    let state = try await database.read { db in
      (try GmailSyncState.all.fetchAll(db).first?.historyID,
       try ContentPiece.where { $0.title.in(["good-1", "good-2"]) }.fetchCount(db))
    }
    #expect(state.0 == "cursor-old")
    #expect(state.1 == 2)
  }

  @Test("Expired history cursor resyncs through the delta read loop and preserves Promotions epoch")
  func expiredCursorResyncs() async throws {
    let held = Self.message(id: "resync-held", unread: true)
    let epoch = Date(timeIntervalSince1970: 1_700_000_000)
    _ = try await GmailInboxIngestor(client: GmailInboxClient(currentInbox: {
      GmailInboxSnapshot(accountID: "jon@example.com", historyID: "resync-h1", messages: [held])
    }), now: { epoch }).ingest(into: database)
    let labelReads = Mutex<[String]>([])
    let fullReads = Mutex<[String]>([])
    let client = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse },
      inboxChangeSet: { _, _, _ in throw GmailInboxHistoryError.expiredCursor },
      inboxResync: { accountID, promotionsSince in
        #expect(accountID == "jon@example.com")
        #expect(promotionsSince == epoch)
        return GmailInboxChangeSet(accountID: accountID, historyID: "resync-h2", pageCount: 2,
          changes: [GmailInboxChange(id: "resync-held", category: .primary),
                    GmailInboxChange(id: "resync-new", category: .promotions)])
      },
      readMessage: { id, category in
        fullReads.withLock { $0.append(id) }
        return Self.simpleMessage(id: id, threadID: "thread-\(id)", subject: id, category: category)
      },
      readLabels: { id in labelReads.withLock { $0.append(id) }; return GmailInboxLabels(isUnread: false) }
    )

    let report = try await GmailInboxIngestor(client: client).ingest(into: database)
    let cursor = try await database.read { db in try GmailSyncState.all.fetchAll(db).first }
    #expect(report.progress.resyncedAfterExpiredCursor == true)
    #expect(labelReads.withLock { $0 } == ["resync-held"])
    #expect(fullReads.withLock { $0 } == ["resync-new"])
    #expect(cursor?.historyID == "resync-h2")
    #expect(cursor?.promotionsSince == epoch)
  }

  @Test("Resync clears only confirmed external departures and ignores inconclusive reads")
  func resyncDepartureChecks() async throws {
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let ids = ["gone", "missing", "still", "error", "disposed"]
    try await seedCursor(ids.map { Self.simpleMessage(id: $0, threadID: "t-\($0)", subject: $0) })
    let pieceIDs = try await database.read { db -> [String: UUID] in
      let artifacts = try Artifact.where { $0.transport.eq(StreamTransport.gmail) }.fetchAll(db)
      return Dictionary(uniqueKeysWithValues: artifacts.compactMap { artifact in
        guard let providerID = artifact.providerID, let id = GmailReadStateService.messageID(from: providerID),
          let pieceID = artifact.contentPieceID else { return nil }
        return (id, pieceID)
      })
    }
    try await database.write { db in
      _ = try GmailDispositionOperations.recordApplied(
        id: UUID(), providerID: "gmail:jon@example.com:message:disposed", operation: .archive,
        at: now, in: db)
    }
    let client = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse },
      inboxChangeSet: { _, _, _ in throw GmailInboxHistoryError.expiredCursor },
      inboxResync: { _, _ in GmailInboxChangeSet(accountID: "jon@example.com", historyID: "cursor-new", pageCount: 2, changes: []) },
      readLabels: { id in
        switch id {
        // "disposed" left the Inbox through Cockpit's own Archive, so only D9 keeps it on Today.
        case "gone", "disposed": return GmailInboxLabels(isUnread: false, isInInbox: false)
        case "missing": throw GmailInboxError(status: 404, reason: nil, message: "gone")
        case "still": return GmailInboxLabels(isUnread: false, isInInbox: true)
        default: throw GmailInboxError(status: 500, reason: nil, message: "temporary")
        }
      }
    )

    let report = try await GmailInboxIngestor(client: client).ingest(into: database)
    let attentionIDs = try await database.read { db in Set(try TodayAttention.all.fetchAll(db).map(\.contentPieceID)) }
    let historyID = try await database.read { db in try GmailSyncState.all.fetchAll(db).first?.historyID }
    #expect(attentionIDs.contains(pieceIDs["gone"]!))
    #expect(attentionIDs.contains(pieceIDs["missing"]!))
    #expect(!attentionIDs.contains(pieceIDs["still"]!))
    #expect(!attentionIDs.contains(pieceIDs["error"]!))
    #expect(!attentionIDs.contains(pieceIDs["disposed"]!))
    #expect(historyID == "cursor-old")
    #expect(report.progress.messagesWritten == 2)
  }

  @Test("Cancelled resync drops uncommitted reads, leaves the cursor and performs no departure clears")
  func cancelledResyncRetriesHeldMessages() async throws {
    try await seedCursor([Self.simpleMessage(id: "left-during-gap", threadID: "t-left", subject: "left")])
    let leftPieceID = try await database.read { db in
      try #require(ContentPiece.where { $0.title.eq("left") }.fetchOne(db)?.id)
    }
    let changes = GmailInboxChangeSet(
      accountID: "jon@example.com", historyID: "cursor-new", pageCount: 2,
      changes: (1...6).map { GmailInboxChange(id: "resync-\($0)", category: .primary) })
    let gate = DeltaReadGate()
    let writeSignal = DeltaWriteSignal()
    let firstClient = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse },
      inboxChangeSet: { _, _, _ in throw GmailInboxHistoryError.expiredCursor },
      inboxResync: { _, _ in changes },
      readMessage: { id, category in
        if id != "resync-6" { await gate.pause(); try Task.checkCancellation() }
        await writeSignal.signal()
        return Self.simpleMessage(id: id, threadID: "t-\(id)", subject: id, category: category)
      },
      readLabels: { _ in GmailInboxLabels(isUnread: false, isInInbox: false) }
    )
    let task = Task {
      try await GmailInboxIngestor(client: firstClient).ingest(into: database)
    }
    await writeSignal.wait()
    task.cancel()
    await gate.release()
    await #expect(throws: CancellationError.self) { _ = try await task.value }
    let partial = try await database.read { db in
      (try GmailSyncState.all.fetchAll(db).first?.historyID,
       try ContentPiece.where { $0.title.eq("resync-6") }.fetchOne(db),
       try TodayAttention.find(leftPieceID).fetchOne(db))
    }
    #expect(partial.0 == "cursor-old")
    #expect(partial.1 == nil)
    #expect(partial.2 == nil)

    let labelReads = Mutex<[String]>([])
    let fullReads = Mutex<[String]>([])
    let retryClient = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse },
      inboxChangeSet: { _, _, _ in throw GmailInboxHistoryError.expiredCursor },
      inboxResync: { _, _ in changes },
      readMessage: { id, category in
        fullReads.withLock { $0.append(id) }
        return Self.simpleMessage(id: id, threadID: "t-\(id)", subject: id, category: category)
      },
      readLabels: { id in
        labelReads.withLock { $0.append(id) }
        return GmailInboxLabels(isUnread: false, isInInbox: id != "left-during-gap")
      }
    )
    _ = try await GmailInboxIngestor(client: retryClient).ingest(into: database)
    #expect(labelReads.withLock { $0 } == ["left-during-gap"])
    #expect(fullReads.withLock { $0.count } == 6)
    let cursor = try await database.read { db in try GmailSyncState.all.fetchAll(db).first }
    #expect(cursor?.historyID == "cursor-new")
  }

  @Test("A full-read failure during resync holds the expired cursor")
  func resyncReadFailureHoldsCursor() async throws {
    try await seedCursor()
    let client = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse },
      inboxChangeSet: { _, _, _ in throw GmailInboxHistoryError.expiredCursor },
      inboxResync: { _, _ in GmailInboxChangeSet(accountID: "jon@example.com", historyID: "cursor-new", pageCount: 2,
        changes: [GmailInboxChange(id: "fails", category: .primary)]) },
      readMessage: { _, _ in throw GmailInboxError(status: 500, reason: nil, message: "server") }
    )
    let report = try await GmailInboxIngestor(client: client).ingest(into: database)
    let cursor = try await database.read { db in try GmailSyncState.all.fetchAll(db).first }
    #expect(report.failures.map(\.messageID) == ["fails"])
    #expect(cursor?.historyID == "cursor-old")
  }

  @Test("A non-expiry history error still fails without starting a resync")
  func nonExpiryHistoryErrorDoesNotResync() async throws {
    try await seedCursor()
    let resyncCalls = Mutex(0)
    let client = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse },
      inboxChangeSet: { _, _, _ in throw GmailInboxError(status: 503, reason: nil, message: "unavailable") },
      inboxResync: { _, _ in resyncCalls.withLock { $0 += 1 }; throw GmailInboxError.noResponse }
    )
    await #expect(throws: GmailInboxError.self) { _ = try await GmailInboxIngestor(client: client).ingest(into: database) }
    #expect(resyncCalls.withLock { $0 } == 0)
  }

  @Test("An account mismatch during resync writes nothing")
  func resyncAccountMismatchWritesNothing() async throws {
    try await seedCursor()
    let client = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse },
      inboxChangeSet: { _, _, _ in throw GmailInboxHistoryError.expiredCursor },
      inboxResync: { _, _ in throw GmailInboxError.accountChanged }
    )
    await #expect(throws: GmailInboxError.self) { _ = try await GmailInboxIngestor(client: client).ingest(into: database) }
    let state = try await database.read { db in
      (try GmailSyncState.all.fetchAll(db).first?.historyID, try Artifact.all.fetchCount(db))
    }
    #expect(state.0 == "cursor-old")
    #expect(state.1 == 0)
  }

  @Test("Older progress records decode and the Mail detail line names resyncs")
  func progressBackwardCompatibilityAndMailDescription() throws {
    let older = """
    {"changesSeen":1,"fullReads":1,"labelsOnlyReads":0,"messagesWritten":1,"failures":0,
    "listingSeconds":0.1,"readingSeconds":0.2,"writingSeconds":0.3}
    """.data(using: .utf8)!
    let decoded = try JSONDecoder().decode(GmailInboxProgress.self, from: older)
    #expect(decoded.resyncedAfterExpiredCursor == nil)
    #expect(decoded.mailDetailDescription.hasPrefix("1 changes · 1 new"))
    var resync = decoded
    resync.resyncedAfterExpiredCursor = true
    #expect(resync.mailDetailDescription.hasPrefix("History expired · resynced · "))
  }

  @Test("A resync lists members oldest first by Gmail id, so the delta loop reads the newest first")
  func resyncChangesOrderByID() {
    let changes = GmailInboxAPI.resyncChanges(
      primaryInboxIDs: ["18c2", "18a1"], promotionsInboxIDs: ["18b0", "18a1", "9ff"])
    expectNoDifference(changes, [
      GmailInboxChange(id: "9ff", category: .promotions),
      GmailInboxChange(id: "18a1", category: .primary),
      GmailInboxChange(id: "18b0", category: .promotions),
      GmailInboxChange(id: "18c2", category: .primary),
    ])
    expectNoDifference(GmailInboxIngestor.newestFirst(changes).first?.id, "18c2")
  }

  @Test("A resync's departure check reads only the resynced account's mail on Today")
  func resyncDepartureCheckIsAccountScoped() async throws {
    _ = try await GmailInboxIngestor(client: GmailInboxClient(currentInbox: {
      GmailInboxSnapshot(accountID: "other@example.com", historyID: "o1",
        messages: [Self.message(id: "theirs", unread: false)])
    })).ingest(into: database)
    try await database.write { db in try GmailSyncState.delete().execute(db) }
    _ = try await GmailInboxIngestor(client: GmailInboxClient(currentInbox: {
      GmailInboxSnapshot(accountID: "jon@example.com", historyID: "j1",
        messages: [Self.message(id: "mine", unread: false)])
    })).ingest(into: database)
    let todayBefore = try await database.read { db in try TodayRequest().fetch(db).rows.count }
    expectNoDifference(todayBefore, 2)

    let labelReads = Mutex<[String]>([])
    let ingestor = GmailInboxIngestor(client: GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse },
      readLabels: { id in
        labelReads.withLock { $0.append(id) }
        throw GmailInboxError(status: 404, reason: nil, message: "gone")
      }))
    let result = await ingestor.reconcileResyncDepartures(
      GmailInboxChangeSet(accountID: "jon@example.com", historyID: "j2", pageCount: 2, changes: []),
      at: Date(timeIntervalSince1970: 5), database: database)

    expectNoDifference(labelReads.withLock { $0 }, ["mine"])
    expectNoDifference(result.reads, 1)
    expectNoDifference(result.cleared, 1)
    let todayAfter = try await database.read { db in try TodayRequest().fetch(db).rows.count }
    expectNoDifference(todayAfter, 1)
  }

  @Test("Delta IDs are read newest first in reverse history order")
  func deltaReadsNewestFirst() {
    let historyOrder = ["oldest", "middle", "newest"].map {
      GmailInboxChange(id: $0, category: .primary)
    }
    #expect(GmailInboxIngestor.newestFirst(historyOrder).map(\.id) == ["newest", "middle", "oldest"])
  }

  @Test("404 reads are departures while other read errors hold the cursor")
  func deltaNotFoundDoesNotHoldCursor() async throws {
    let held = Self.message(id: "vanished-held", unread: true)
    let first = try await GmailInboxIngestor(client: GmailInboxClient(currentInbox: {
      GmailInboxSnapshot(accountID: "jon@example.com", historyID: "departure-h1", messages: [held])
    })).ingest(into: database)
    let pieceID = try #require(first.contentPieces.first?.id)
    let changes = GmailInboxChangeSet(
      accountID: "jon@example.com", historyID: "departure-h2", pageCount: 1,
      changes: [GmailInboxChange(id: "vanished-held", category: .primary),
                GmailInboxChange(id: "vanished-new", category: .primary),
                GmailInboxChange(id: "server-error", category: .primary)]
    )
    let client = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse }, inboxChangeSet: { _, _, _ in changes },
      readMessage: { id, _ in
        if id == "server-error" { throw GmailInboxError(status: 500, reason: nil, message: "server") }
        throw GmailInboxError(status: 404, reason: nil, message: "gone")
      },
      readLabels: { _ in throw GmailInboxError(status: 404, reason: nil, message: "gone") }
    )

    let report = try await GmailInboxIngestor(client: client).ingest(into: database)
    let cursor = try await database.read { db in try GmailSyncState.all.fetchAll(db).first }
    let today = try await database.read { db in try TodayRequest().fetch(db).rows }

    #expect(report.failures.map(\.messageID) == ["server-error"])
    #expect(cursor?.historyID == "departure-h1")
    #expect(today.map(\.id) == [])
    let retainedPiece = try await database.read { db in try ContentPiece.find(pieceID).fetchOne(db) }
    #expect(retainedPiece != nil)
  }

  @Test("A cancelled delta drops landed but uncommitted reads and retries them")
  func cancelledDeltaKeepsProgress() async throws {
    _ = try await GmailInboxIngestor(client: GmailInboxClient(currentInbox: {
      GmailInboxSnapshot(accountID: "jon@example.com", historyID: "cancel-h1", messages: [])
    })).ingest(into: database)
    let gate = DeltaReadGate()
    let wrote = DeltaWriteSignal()
    let persistedProgress = Mutex<GmailInboxProgress?>(nil)
    let changes = GmailInboxChangeSet(
      accountID: "jon@example.com", historyID: "cancel-h2", pageCount: 1,
      changes: (1...6).map { GmailInboxChange(id: "new-\($0)", category: .primary) })
    let firstPass = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse }, inboxChangeSet: { _, _, _ in changes },
      readMessage: { id, category in
        if id != "new-6" {
          await gate.pause()
          try Task.checkCancellation()
        }
        await wrote.signal()
        return Self.simpleMessage(id: id, threadID: "thread-\(id)", subject: id, category: category)
      },
      readLabels: { _ in GmailInboxLabels(isUnread: false) }
    )
    let task = Task {
      try await GmailInboxIngestor(client: firstPass, progress: { value in
        persistedProgress.withLock { $0 = value }
      }).ingest(into: database)
    }

    await wrote.wait()
    task.cancel()
    await gate.release()
    do {
      _ = try await task.value
      Issue.record("Expected the cancelled delta pass to throw")
    } catch is CancellationError {
      // Expected: reads that had not reached their batch commit are retried next time.
    }

    let cursorAfterCancel = try await database.read { db in try GmailSyncState.all.fetchAll(db).first }
    let writtenPiece = try await database.read { db in
      try ContentPiece.where { $0.title.eq("new-6") }.fetchOne(db)
    }
    #expect(cursorAfterCancel?.historyID == "cancel-h1")
    #expect(writtenPiece == nil)
    #expect(persistedProgress.withLock { $0?.messagesWritten } == 0)

    let fullReads = Mutex<[String]>([])
    let labelReads = Mutex<[String]>([])
    let retryClient = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse }, inboxChangeSet: { _, _, _ in changes },
      readMessage: { id, category in
        fullReads.withLock { $0.append(id) }
        return Self.simpleMessage(id: id, threadID: "thread-\(id)", subject: id, category: category)
      },
      readLabels: { id in
        labelReads.withLock { $0.append(id) }
        return GmailInboxLabels(isUnread: false)
      }
    )
    let retried = try await GmailInboxIngestor(client: retryClient).ingest(into: database)
    #expect(labelReads.withLock { $0 }.isEmpty)
    #expect(fullReads.withLock { $0 }.count == 6)
    #expect(retried.progress.labelsOnlyReads == 0)
    #expect(retried.progress.fullReads == 6)
    let cursorAfterRetry = try await database.read { db in try GmailSyncState.all.fetchAll(db).first }
    #expect(cursorAfterRetry?.historyID == "cancel-h2")
  }

  @Test("A cancelled queued delta commit is not counted as failed and is retried")
  func cancelledDeltaCommitRetriesRead() async throws {
    _ = try await GmailInboxIngestor(client: GmailInboxClient(currentInbox: {
      GmailInboxSnapshot(accountID: "jon@example.com", historyID: "commit-cancel-h1", messages: [])
    })).ingest(into: database)
    let writerReady = DeltaWriteSignal()
    let releaseWriter = DispatchSemaphore(value: 0)
    let heldWriter = Task {
      try await database.write { _ in
        Task { await writerReady.signal() }
        releaseWriter.wait()
      }
    }
    await writerReady.wait()
    let writeCalled = DeltaWriteSignal()
    let readIDs = Mutex<[String]>([])
    let progress = Mutex<GmailInboxProgress?>(nil)
    let changes = GmailInboxChangeSet(accountID: "jon@example.com", historyID: "commit-cancel-h2",
      pageCount: 1, changes: [GmailInboxChange(id: "commit-cancel-message", category: .primary)])
    let client = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse }, inboxChangeSet: { _, _, _ in changes },
      readMessage: { id, category in
        readIDs.withLock { $0.append(id) }
        return Self.simpleMessage(id: id, threadID: "thread-\(id)", subject: id, category: category)
      }, readLabels: { _ in GmailInboxLabels(isUnread: false) })
    let ingestor = GmailInboxIngestor(client: client, progress: { value in progress.withLock { $0 = value } },
      writeClock: { Task { await writeCalled.signal() }; return ProcessInfo.processInfo.systemUptime })
    let task = Task { try await ingestor.ingest(into: database) }
    await writeCalled.wait()
    task.cancel()
    releaseWriter.signal()
    _ = try await heldWriter.value
    await #expect(throws: CancellationError.self) { _ = try await task.value }

    let saved = try await database.read { db in try GmailSyncState.all.fetchAll(db).first }
    #expect(saved?.historyID == "commit-cancel-h1")
    #expect(progress.withLock { $0?.messagesWritten } == 0)
    #expect(progress.withLock { $0?.failures } == 0)
    #expect(progress.withLock { $0?.writeBreakdown?.rolledBack } == 1)
    #expect(progress.withLock { $0?.writeBreakdown?.rolledBackMessages } == 1)

    let retryIDs = Mutex<[String]>([])
    let retry = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse }, inboxChangeSet: { _, _, _ in changes },
      readMessage: { id, category in
        retryIDs.withLock { $0.append(id) }
        return Self.simpleMessage(id: id, threadID: "thread-\(id)", subject: id, category: category)
      }, readLabels: { _ in GmailInboxLabels(isUnread: false) })
    let retried = try await GmailInboxIngestor(client: retry).ingest(into: database)
    #expect(readIDs.withLock { $0 } == ["commit-cancel-message"])
    #expect(retryIDs.withLock { $0 } == ["commit-cancel-message"])
    #expect(retried.progress.fullReads == 1)
    #expect(retried.progress.labelsOnlyReads == 0)
  }

  @Test("Cancellation after a finished delta commit preserves it and re-reads later messages")
  func cancelledDeltaAfterFinishedCommit() async throws {
    _ = try await GmailInboxIngestor(client: GmailInboxClient(currentInbox: {
      GmailInboxSnapshot(accountID: "jon@example.com", historyID: "finished-h1", messages: [])
    })).ingest(into: database)
    let gate = DeltaReadGate()
    let firstCommitFinished = DeltaWriteSignal()
    let changes = GmailInboxChangeSet(accountID: "jon@example.com", historyID: "finished-h2", pageCount: 1,
      changes: (1...12).map { GmailInboxChange(id: "finished-\($0)", category: .primary) })
    let firstPass = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse }, inboxChangeSet: { _, _, _ in changes },
      readMessage: { id, category in
        if let number = Int(id.replacingOccurrences(of: "finished-", with: "")), number <= 6 {
          await gate.pause()
          try Task.checkCancellation()
        }
        return Self.simpleMessage(id: id, threadID: "thread-\(id)", subject: id, category: category)
      }, readLabels: { _ in GmailInboxLabels(isUnread: false) })
    let task = Task {
      try await GmailInboxIngestor(client: firstPass, progress: { progress in
        if progress.messagesWritten >= 6 { await firstCommitFinished.signal() }
      }).ingest(into: database)
    }
    await firstCommitFinished.wait()
    task.cancel()
    await gate.release()
    await #expect(throws: CancellationError.self) { _ = try await task.value }

    let partial = try await database.read { db in
      (try GmailSyncState.all.fetchAll(db).first?.historyID,
       try ContentPiece.where { $0.title.like("finished-%") }.fetchCount(db))
    }
    #expect(partial.0 == "finished-h1")
    #expect(partial.1 == 6)

    let fullReads = Mutex<[String]>([])
    let labelReads = Mutex<[String]>([])
    let retry = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse }, inboxChangeSet: { _, _, _ in changes },
      readMessage: { id, category in
        fullReads.withLock { $0.append(id) }
        return Self.simpleMessage(id: id, threadID: "thread-\(id)", subject: id, category: category)
      }, readLabels: { id in labelReads.withLock { $0.append(id) }; return GmailInboxLabels(isUnread: false) })
    let retried = try await GmailInboxIngestor(client: retry).ingest(into: database)
    #expect(retried.progress.fullReads == 6)
    #expect(retried.progress.labelsOnlyReads == 6)
    #expect(fullReads.withLock { Set($0) } == Set((1...6).map { "finished-\($0)" }))
    #expect(labelReads.withLock { Set($0) } == Set((7...12).map { "finished-\($0)" }))
  }

  @Test("A cancelled delta stops queuing reads and leaves them out of the breakdown")
  func cancelledDeltaStopsQueuingReads() async throws {
    _ = try await GmailInboxIngestor(client: GmailInboxClient(currentInbox: {
      GmailInboxSnapshot(accountID: "jon@example.com", historyID: "drain-h1", messages: [])
    })).ingest(into: database)
    let gate = DeltaReadGate()
    let wrote = DeltaWriteSignal()
    let readIDs = Mutex<[String]>([])
    let persistedProgress = Mutex<GmailInboxProgress?>(nil)
    // Twelve changes, twice the read window; only the newest one's read completes before cancel.
    let changes = GmailInboxChangeSet(
      accountID: "jon@example.com", historyID: "drain-h2", pageCount: 1,
      changes: (1...12).map { GmailInboxChange(id: "new-\($0)", category: .primary) })
    let client = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse }, inboxChangeSet: { _, _, _ in changes },
      readMessage: { id, category in
        readIDs.withLock { $0.append(id) }
        if id != "new-12" {
          await gate.pause()
          throw URLError(.cancelled)
        }
        await wrote.signal()
        return Self.simpleMessage(id: id, threadID: "thread-\(id)", subject: id, category: category)
      },
      readLabels: { _ in GmailInboxLabels(isUnread: false) }
    )
    let task = Task {
      try await GmailInboxIngestor(client: client, progress: { value in
        persistedProgress.withLock { $0 = value }
      }).ingest(into: database)
    }

    await wrote.wait()
    task.cancel()
    await gate.release()
    await #expect(throws: CancellationError.self) { _ = try await task.value }

    let progress = persistedProgress.withLock { $0 }
    #expect(readIDs.withLock { $0.count } <= GmailInboxAPI.maxConcurrentMessageReads + 1)
    #expect(progress?.fullReads == 0)
    #expect(progress?.messagesWritten == 0)
    #expect(progress?.failures == 0)
  }

  @Test("One sync links old unresolved mail and still links each newly recorded message")
  func reconciliationRunsAfterMessageWrites() async throws {
    let streamID = UUID()
    let orphanPieceID = UUID()
    let orphanArtifactID = UUID()
    let provenance = GmailArtifactProvenance(
      accountID: "jon@example.com", messageID: "old-unlinked", threadID: "old-thread",
      rfcMessageID: nil, listUnsubscribe: nil, listID: "Letters <letters.example.com>",
      precedence: "bulk", senderAddress: "letters@example.com", sendingDomain: "example.com",
      dkimDomain: nil, toRecipientCount: 1, ccRecipientCount: 0)
    let provenanceJSON = String(data: try JSONEncoder().encode(provenance), encoding: .utf8)
    try await database.write { db in
      try Stream.insert {
        Stream.Draft(Stream(
          id: streamID, name: "Letters", publisher: "Dispatch", transport: .gmail,
          locator: "letters@example.com"))
      }.execute(db)
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(
          id: orphanPieceID, kind: .email, title: "Older issue", publisher: "Dispatch",
          createdAt: .distantPast))
      }.execute(db)
      try Artifact.insert {
        Artifact.Draft(Artifact(
          id: orphanArtifactID, transport: .gmail, providerID: "gmail:older-unlinked",
          acquiredAt: .distantPast, providerProvenance: provenanceJSON, contentPieceID: orphanPieceID))
      }.execute(db)
    }
    let messages = (1...3).map { index in
      GmailInboxMessage(
        id: "followed-\(index)", threadID: "thread-\(index)",
        headers: [
          GmailInboxHeader(name: "From", value: "Dispatch <letters@example.com>"),
          GmailInboxHeader(name: "Subject", value: "Issue \(index)"),
          GmailInboxHeader(name: "List-ID", value: "Letters <letters.example.com>"),
          GmailInboxHeader(name: "Precedence", value: "bulk"),
        ], bodyPlainText: "Issue body \(index)", labelIDs: ["INBOX"])
    }
    let ingestor = GmailInboxIngestor(client: GmailInboxClient(currentInbox: {
      GmailInboxSnapshot(accountID: "jon@example.com", historyID: "reconcile-1", messages: messages)
    }))

    let report = try await ingestor.ingest(into: database)

    #expect(report.messageCount == 3)
    let values = try await database.read { db in
      let oldArtifact = try Artifact.find(orphanArtifactID).fetchOne(db)
      let oldPiece = try ContentPiece.find(orphanPieceID).fetchOne(db)
      let newArtifacts = try Artifact.all.fetchAll(db).filter { $0.providerID?.contains("followed-") == true }
      return (oldArtifact?.streamID, oldPiece?.emailTreatment, newArtifacts.map(\.streamID))
    }
    #expect(values.0 == streamID)
    #expect(values.1 == .newsletter)
    #expect(values.2.count == 3)
    #expect(values.2.allSatisfy { $0 == streamID })
  }

  @Test("Gmail UNREAD labels are mirrored on insert and every re-read")
  func unreadMirrorTracksMessageLabels() async throws {
    let unread = GmailInboxSnapshot(
      accountID: "jon@example.com", historyID: "read-state-1",
      messages: [Self.message(id: "read-state-message", unread: true)])
    let read = GmailInboxSnapshot(
      accountID: "jon@example.com", historyID: "read-state-2",
      messages: [Self.message(id: "read-state-message", unread: false)])
    let ingestor = GmailInboxIngestor(
      client: GmailInboxClient(
        currentInbox: { unread },
        inboxChanges: { _, _, _ in read }
      ), now: { Date(timeIntervalSince1970: 10) }
    )

    let first = try await ingestor.ingest(into: database)
    let pieceID = try #require(first.contentPieces.first?.id)
    var artifacts = try await database.read { db in
      try Artifact.where { $0.contentPieceID.eq(pieceID) }.fetchAll(db)
    }
    #expect(artifacts.first?.providerIsUnread == true)
    try await database.write { db in
      try Artifact.insert {
        Artifact.Draft(Artifact(
          id: UUID(), transport: .gmail,
          providerID: "gmail:jon@example.com:message:read-state-second",
          acquiredAt: Date(timeIntervalSince1970: 11), providerIsUnread: false,
          contentPieceID: pieceID
        ))
      }.execute(db)
    }
    let queue = try await database.read { db in try TodayReadingQueueRequest().fetch(db).rows }
    #expect(queue.first(where: { $0.id == pieceID })?.isUnread == true)

    _ = try await ingestor.ingest(into: database)
    artifacts = try await database.read { db in
      try Artifact.where { $0.contentPieceID.eq(pieceID) }.fetchAll(db)
    }
    #expect(artifacts.first?.providerIsUnread == false)
    let today = try await database.read { db in try TodayRequest().fetch(db).rows }
    #expect(today.first(where: { $0.id == pieceID })?.isUnread == false)
  }

  @Test("legacy Today unread refresh runs once and records completion")
  func legacyUnreadRefreshRunsOnce() async throws {
    let snapshot = GmailInboxSnapshot(
      accountID: "jon@example.com", historyID: "refresh-1",
      messages: [
        Self.message(id: "refresh-message", unread: false),
        Self.message(id: "not-today-refresh-message", unread: false),
      ])
    let calls = Mutex<[[String]]>([])
    let initialIngestor = GmailInboxIngestor(
      client: GmailInboxClient(currentInbox: { snapshot }),
      now: { Date(timeIntervalSince1970: 20) }
    )
    _ = try await initialIngestor.ingest(into: database)
    let pieceIDsByMessage: [String: ContentPiece.ID] = try await database.read { db in
      Dictionary(uniqueKeysWithValues: try Artifact.all.fetchAll(db).compactMap { artifact in
        guard let pieceID = artifact.contentPieceID, let providerID = artifact.providerID else { return nil }
        return (providerID, pieceID)
      })
    }
    let pieceID = try #require(pieceIDsByMessage["gmail:jon@example.com:message:refresh-message"])
    let notTodayID = try #require(pieceIDsByMessage["gmail:jon@example.com:message:not-today-refresh-message"])
    // Keep a separate row outside Today while the target remains visible.
    try await database.write { db in
      try TodayAttentionOperations.clear(notTodayID, at: Date(timeIntervalSince1970: 19), in: db)
    }
    try await database.write { db in
      let targetIDs: [ContentPiece.ID?] = [pieceID, notTodayID]
      try Artifact.where { $0.contentPieceID.in(targetIDs) }
        .update { $0.providerIsUnread = #bind(nil as Bool?) }.execute(db)
    }
    let refreshIngestor = GmailInboxIngestor(
      client: GmailInboxClient(
        currentInbox: { snapshot },
        inboxChanges: { _, _, _ in
          GmailInboxSnapshot(accountID: "jon@example.com", historyID: "refresh-2", messages: [])
        },
        refreshUnreadStates: { ids in
          calls.withLock { $0.append(ids) }
          return Dictionary(uniqueKeysWithValues: ids.map { ($0, true) })
        }
      ), now: { Date(timeIntervalSince1970: 20) }
    )

    _ = try await refreshIngestor.ingest(into: database)
    _ = try await refreshIngestor.ingest(into: database)
    #expect(calls.withLock { $0.count } == 1)
    #expect(calls.withLock { $0.first } == ["refresh-message"])
    let cursor = try await database.read { db in try GmailSyncState.all.fetchAll(db).first }
    #expect(cursor?.readStateRefreshCompletedAt == Date(timeIntervalSince1970: 20))
    let today = try await database.read { db in try TodayRequest().fetch(db).rows }
    #expect(today.first(where: { $0.id == pieceID })?.isUnread == true)
  }

  @Test("Reader marks read on open, retries quiet failures, and marks read mail unread")
  @MainActor
  func readStateServiceMutatesMirrorQuietly() async throws {
    let ingestor = GmailInboxIngestor(
      client: GmailInboxClient(currentInbox: {
        GmailInboxSnapshot(
          accountID: "jon@example.com",
          messages: [Self.message(id: "service-unread", unread: true)]
        )
      }), now: { Date(timeIntervalSince1970: 30) }
    )
    let report = try await ingestor.ingest(into: database)
    let pieceID = try #require(report.contentPieces.first?.id)
    try await database.write { db in
      try Artifact.insert {
        Artifact.Draft(Artifact(
          id: UUID(), transport: .gmail,
          providerID: "gmail:jon@example.com:message:service-unread-second",
          acquiredAt: Date(timeIntervalSince1970: 31), providerIsUnread: true, contentPieceID: pieceID
        ))
      }.execute(db)
    }
    let calls = Mutex<[String]>([])
    let readClient = GmailReadStateClient(
      markRead: { messageID in calls.withLock { $0.append("read:\(messageID)") } },
      markUnread: { messageID in calls.withLock { $0.append("unread:\(messageID)") } }
    )
    let model = withDependencies { $0.gmailReadStateClient = readClient } operation: {
      ContentPieceReaderModel(contentPieceID: pieceID)
    }
    try await model.$content.load()

    let membershipBefore = try await database.read { db in
      (try TodayRequest().fetch(db).rows.map(\.id), try TodayReadingQueueRequest().fetch(db).rows.map(\.id))
    }

    await model.markReadOnOpenIfNeeded()
    #expect(Set(calls.withLock { $0 }) == ["read:service-unread", "read:service-unread-second"])
    var artifacts = try await database.read { db in
      try Artifact.where { $0.contentPieceID.eq(pieceID) }.fetchAll(db)
    }
    #expect(artifacts.allSatisfy { $0.providerIsUnread == false })
    await model.markReadOnOpenIfNeeded()
    #expect(calls.withLock { $0 }.count == 2)

    try await database.write { db in
      try Artifact.where { $0.contentPieceID.eq(pieceID) }
        .update { $0.providerIsUnread = #bind(false) }.execute(db)
    }
    await model.markUnread()
    #expect(Set(calls.withLock { $0 }.filter { $0.hasPrefix("unread:") }) == [
      "unread:service-unread", "unread:service-unread-second",
    ])
    artifacts = try await database.read { db in
      try Artifact.where { $0.contentPieceID.eq(pieceID) }.fetchAll(db)
    }
    #expect(artifacts.allSatisfy { $0.providerIsUnread == true })
    let membershipAfter = try await database.read { db in
      (try TodayRequest().fetch(db).rows.map(\.id), try TodayReadingQueueRequest().fetch(db).rows.map(\.id))
    }
    #expect(membershipAfter.0 == membershipBefore.0)
    #expect(membershipAfter.1 == membershipBefore.1)

    let failingService = GmailReadStateService(client: GmailReadStateClient(
      markRead: { _ in throw TestReadStateError.offline }, markUnread: { _ in }
    ))
    await failingService.markReadOnOpen(contentPieceID: pieceID, in: database)
    artifacts = try await database.read { db in
      try Artifact.where { $0.contentPieceID.eq(pieceID) }.fetchAll(db)
    }
    #expect(artifacts.allSatisfy { $0.providerIsUnread == true })

    let rssID = UUID()
    try await database.write { db in
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(
          id: rssID, kind: .article, title: "RSS", publisher: "Feed", createdAt: .distantPast))
      }.execute(db)
    }
    let rssModel = withDependencies { $0.gmailReadStateClient = readClient } operation: {
      ContentPieceReaderModel(contentPieceID: rssID)
    }
    try await rssModel.$content.load()
    #expect(!rssModel.isUnread)
    await rssModel.markReadOnOpenIfNeeded()
    #expect(calls.withLock { $0 }.filter { $0.hasPrefix("read:") }.count == 2)
  }

  @Test("partial legacy refresh updates readable messages and leaves deleted messages unknown")
  func partialLegacyUnreadRefreshCompletesWithMissingMessage() async throws {
    let snapshot = GmailInboxSnapshot(
      accountID: "jon@example.com", historyID: "partial-refresh-1",
      messages: [Self.message(id: "readable-refresh", unread: false),
        Self.message(id: "deleted-refresh", unread: false)])
    let initial = try await GmailInboxIngestor(
      client: GmailInboxClient(currentInbox: { snapshot }), now: { Date(timeIntervalSince1970: 21) }
    ).ingest(into: database)
    try await database.write { db in
      let pieceIDs: [ContentPiece.ID?] = initial.contentPieces.map { $0.id }
      try Artifact.where { $0.contentPieceID.in(pieceIDs) }
        .update { $0.providerIsUnread = #bind(nil as Bool?) }.execute(db)
    }
    let ingestor = GmailInboxIngestor(
      client: GmailInboxClient(
        currentInbox: { snapshot },
        inboxChanges: { _, _, _ in
          GmailInboxSnapshot(accountID: "jon@example.com", historyID: "partial-refresh-2", messages: [])
        },
        refreshUnreadStates: { _ in ["readable-refresh": true] }
      ), now: { Date(timeIntervalSince1970: 22) }
    )

    _ = try await ingestor.ingest(into: database)
    let artifacts = try await database.read { db in try Artifact.all.fetchAll(db) }
    #expect(artifacts.first(where: { $0.providerID?.hasSuffix(":message:readable-refresh") == true })?
      .providerIsUnread == true)
    #expect(artifacts.first(where: { $0.providerID?.hasSuffix(":message:deleted-refresh") == true })?
      .providerIsUnread == nil)
    let cursor = try await database.read { db in try GmailSyncState.all.fetchAll(db).first }
    #expect(cursor?.readStateRefreshCompletedAt == Date(timeIntervalSince1970: 22))
  }

  @Test("Missing body is an honest teaser while classification headers remain readable")
  func bodylessMessageRetainsProvenance() async throws {
    let message = GmailInboxMessage(
      id: "message-2", threadID: "thread-2",
      headers: [
        GmailInboxHeader(name: "From", value: "Jordan <jordan@friends.example>"),
        GmailInboxHeader(name: "Subject", value: "Dinner"),
        GmailInboxHeader(name: "To", value: "jon@example.com"),
      ]
    )
    let snapshot = GmailInboxSnapshot(accountID: "jon@example.com", messages: [message])
    let report = try await GmailInboxIngestor(
      client: GmailInboxClient(currentInbox: { snapshot }), now: { .distantPast }
    ).ingest(into: database)

    expectNoDifference(report.contentPieces.first?.bodyCompleteness, .teaser)
    let contentPieceID = try #require(report.contentPieces.first).id
    let artifact = try await database.read { db in
      try Artifact.where { $0.contentPieceID.eq(contentPieceID) }.fetchOne(db)
    }
    let provenance = try JSONDecoder().decode(
      GmailArtifactProvenance.self, from: try #require(artifact?.providerProvenance?.data(using: .utf8))
    )
    expectNoDifference(provenance.sendingDomain, "friends.example")
    expectNoDifference(provenance.toRecipientCount, 1)
    expectNoDifference(provenance.ccRecipientCount, 0)
  }

  @Test("Delta keeps changed messages by Primary or epoch-scoped Promotions membership")
  func deltaSelectsByInboxMembership() {
    // Gmail may label a message CATEGORY_UPDATES while folding it into Primary. Membership uses
    // category:primary, and Promotions is admitted only by its independent fixed-epoch search.
    let changed = ["updates-in-primary", "personal", "new-promo", "old-promo", "archived"]
    let primary: Set<String> = ["personal", "updates-in-primary"]
    let promotions: Set<String> = ["new-promo"]
    let membership = GmailInboxAPI.changedInboxMembership(
      changedIDs: changed, primaryInboxIDs: primary, promotionsInboxIDs: promotions)
    expectNoDifference(membership, [
      "updates-in-primary": .primary, "personal": .primary, "new-promo": .promotions,
    ])
    // An old promo or an archived message is outside both sets and becomes a no-op departure.
    expectNoDifference(
      GmailInboxAPI.departedChangedIDs(changedIDs: changed, heldInboxIDs: primary.union(promotions)),
      ["old-promo", "archived"]
    )
  }

  @Test("Promotions membership is epoch-scoped and joins Primary only for changed messages")
  func promotionsMembershipUsesFixedEpoch() {
    let epoch = Date(timeIntervalSince1970: 1_790_000_000)
    let query = Dictionary(uniqueKeysWithValues: GmailInboxAPI.promotionsQuery(since: epoch).map {
      ($0.name, $0.value ?? "")
    })
    #expect(query["labelIds"] == "INBOX")
    #expect(query["q"] == "category:promotions after:1790000000")
    #expect(query["maxResults"] == "500")

    let changed = ["primary", "new-promo", "old-promo", "archived"]
    let membership = GmailInboxAPI.changedInboxMembership(
      changedIDs: changed,
      primaryInboxIDs: ["primary"],
      promotionsInboxIDs: ["new-promo"]
    )
    expectNoDifference(membership, ["primary": .primary, "new-promo": .promotions])
    expectNoDifference(
      GmailInboxAPI.departedChangedIDs(changedIDs: changed, heldInboxIDs: Set(membership.keys)),
      ["old-promo", "archived"]
    )
  }

  @Test("A first sync sets the Promotions epoch on the backfill path and the next delta uses it")
  func firstSyncSetsPromotionsEpoch() async throws {
    let times = Mutex([Date(timeIntervalSince1970: 1_790_000_010), Date(timeIntervalSince1970: 1_790_000_020)])
    let epochs = Mutex<[Date]>([])
    let client = GmailInboxClient(
      currentInbox: {
        GmailInboxSnapshot(accountID: "jon@example.com", historyID: "fresh-h1", messages: [])
      },
      inboxChanges: { _, _, epoch in
        epochs.withLock { $0.append(epoch) }
        return GmailInboxSnapshot(accountID: "jon@example.com", historyID: "fresh-h2", messages: [])
      }
    )
    let ingestor = GmailInboxIngestor(client: client, now: {
      times.withLock { $0.removeFirst() }
    })

    // The backfill reads Primary only through `currentInbox`, so no Promotions epoch is passed.
    _ = try await ingestor.ingest(into: database)
    let first = try await database.read { db in try GmailSyncState.all.fetchAll(db).first }
    #expect(first?.promotionsSince == Date(timeIntervalSince1970: 1_790_000_010))
    #expect(epochs.withLock { $0 }.isEmpty)

    _ = try await ingestor.ingest(into: database)
    let second = try await database.read { db in try GmailSyncState.all.fetchAll(db).first }
    #expect(epochs.withLock { $0 } == [Date(timeIntervalSince1970: 1_790_000_010)])
    #expect(second?.promotionsSince == first?.promotionsSince)
  }

  @Test("Legacy cursors acquire one Promotions epoch and provenance tracks delta membership")
  func legacyCursorAcquiresPromotionsEpoch() async throws {
    let cursorDate = Date(timeIntervalSince1970: 1_790_000_000)
    try await database.write { db in
      try GmailSyncState.upsert {
        GmailSyncState.Draft(GmailSyncState(
          accountID: "jon@example.com", historyID: "legacy-h1", updatedAt: cursorDate))
      }.execute(db)
    }

    let times = Mutex([Date(timeIntervalSince1970: 1_790_000_010), Date(timeIntervalSince1970: 1_790_000_020)])
    let epochs = Mutex<[Date]>([])
    let readCount = Mutex(0)
    let client = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse },
      inboxChanges: { _, _, epoch in
        epochs.withLock { $0.append(epoch) }
        let category = readCount.withLock { count in
          defer { count += 1 }
          return count == 0 ? GmailInboxCategory.promotions : .primary
        }
        return GmailInboxSnapshot(
          accountID: "jon@example.com", historyID: "legacy-h2",
          messages: [Self.simpleMessage(
            id: "epoch-promo", threadID: "epoch-thread", subject: "Offer", category: category)])
      }
    )
    let ingestor = GmailInboxIngestor(client: client, now: {
      times.withLock { $0.removeFirst() }
    })

    let firstReport = try await ingestor.ingest(into: database)
    let first = try await database.read { db in try GmailSyncState.all.fetchAll(db).first }
    #expect(first?.promotionsSince == Date(timeIntervalSince1970: 1_790_000_010))
    let pieceID = try #require(firstReport.contentPieces.first?.id)
    let firstProvenance = try await provenance(for: pieceID)
    #expect(firstProvenance?.inboxCategory == .promotions)

    _ = try await ingestor.ingest(into: database)
    let second = try await database.read { db in try GmailSyncState.all.fetchAll(db).first }
    #expect(epochs.withLock { $0 } == [
      Date(timeIntervalSince1970: 1_790_000_010), Date(timeIntervalSince1970: 1_790_000_010),
    ])
    #expect(second?.promotionsSince == first?.promotionsSince)
    #expect((try await provenance(for: pieceID))?.inboxCategory == .primary)
  }

  private func provenance(for pieceID: ContentPiece.ID) async throws -> GmailArtifactProvenance? {
    try await database.read { db in
      guard let text = try Artifact.where({ $0.contentPieceID.eq(pieceID) })
        .fetchOne(db)?.providerProvenance
      else { return nil }
      return try JSONDecoder().decode(GmailArtifactProvenance.self, from: Data(text.utf8))
    }
  }

  @Test("A message trashed in Gmail is reconciled out of Today on the next delta sync")
  func departedMessageIsClearedFromToday() async throws {
    let client = GmailInboxClient(
      currentInbox: {
        GmailInboxSnapshot(
          accountID: "jon@example.com", historyID: "h1",
          messages: [Self.simpleMessage(id: "message-1", threadID: "thread-1", subject: "Morning")]
        )
      },
      inboxChanges: { _, _, _ in
        // The delta observed message-1 change (it left Primary in Gmail) and carried no new mail.
        GmailInboxSnapshot(
          accountID: "jon@example.com", historyID: "h2",
          messages: [], departedMessageIDs: ["message-1"]
        )
      }
    )
    let ingestor = GmailInboxIngestor(client: client, now: { Date(timeIntervalSince1970: 1) })

    // First sync lands message-1 on Today.
    let first = try await ingestor.ingest(into: database)
    let pieceID = try #require(first.contentPieces.first).id
    let beforeRows = try await database.read { db in try TodayRequest().fetch(db).rows }
    expectNoDifference(beforeRows.map(\.id), [pieceID])

    // Second sync reconciles the Gmail-side departure: the row leaves Today, but the Artifact and
    // ContentPiece are untouched (custody is not a Today decision) and no provider write is made.
    _ = try await ingestor.ingest(into: database)
    let afterRows = try await database.read { db in try TodayRequest().fetch(db).rows }
    expectNoDifference(afterRows, [])
    let cleared = try await database.read { db in try TodayAttention.all.fetchAll(db).map(\.contentPieceID) }
    expectNoDifference(cleared, [pieceID])
    let artifacts = try await database.read { db in
      try Artifact.where { $0.contentPieceID.eq(pieceID) }.fetchCount(db)
    }
    expectNoDifference(artifacts, 1)
    let dispositions = try await database.read { db in try GmailDispositionLogEntry.fetchCount(db) }
    expectNoDifference(dispositions, 0)
  }

  @Test("A Cockpit archive that Gmail later reports departed is still restored by Undo (D9)")
  func cockpitArchiveIsNotStrandedByReconciliation() async throws {
    let client = GmailInboxClient(
      currentInbox: {
        GmailInboxSnapshot(
          accountID: "jon@example.com", historyID: "h1",
          messages: [Self.simpleMessage(id: "message-1", threadID: "thread-1", subject: "Morning")]
        )
      },
      inboxChanges: { _, _, _ in
        // Cockpit's Archive removed INBOX in Gmail, so the next delta reports message-1 as departed —
        // exactly like an external archive. Reconciliation must tell the two apart.
        GmailInboxSnapshot(
          accountID: "jon@example.com", historyID: "h2",
          messages: [], departedMessageIDs: ["message-1"]
        )
      }
    )
    let ingestor = GmailInboxIngestor(client: client, now: { Date(timeIntervalSince1970: 1) })
    let first = try await ingestor.ingest(into: database)
    let pieceID = try #require(first.contentPieces.first).id

    // Archive from Cockpit: the barrier writes the reversible log entry, and TodayRequest hides the row.
    let log = CallLog()
    let service = GmailDispositionService(client: log.client, now: { Date(timeIntervalSince1970: 2) })
    _ = try await service.apply(.archive, toContentPieceID: pieceID, in: database)
    let afterArchive = try await database.read { db in try TodayRequest().fetch(db).rows }
    expectNoDifference(afterArchive, [])

    // A delta sync now reports the Gmail-side departure. Because Cockpit caused it (an un-reversed
    // disposition), reconciliation must NOT record a terminal attention marker (D9): doing so would
    // shadow the reversible log entry and strand the row off Today after Undo.
    _ = try await ingestor.ingest(into: database)
    let markers = try await database.read { db in
      try TodayAttention.all.fetchAll(db).map(\.contentPieceID)
    }
    expectNoDifference(markers, [])

    // Undo reverses the disposition and returns the row to Today.
    let entry = try #require(
      try await database.read { db in
        try GmailDispositionOperations.activeDisposition(forContentPieceID: pieceID, in: db)
      })
    try await service.undo(entry, in: database)
    let afterUndo = try await database.read { db in try TodayRequest().fetch(db).rows }
    expectNoDifference(afterUndo.map(\.id), [pieceID])
    expectNoDifference(log.calls, ["archive:message-1", "reAddInbox:message-1"])
  }

  @Test("Delta sync: once a cursor commits, a re-read goes through history.list and never re-lists the Inbox")
  func deltaSyncReadsFromCommittedCursor() async throws {
    let listCalls = Mutex(0)
    let deltaArgs = Mutex<[String]>([])
    let client = GmailInboxClient(
      currentInbox: {
        listCalls.withLock { $0 += 1 }
        return GmailInboxSnapshot(
          accountID: "Jon@Example.com", historyID: "h1",
          messages: [Self.simpleMessage(id: "message-1", threadID: "thread-1", subject: "First")]
        )
      },
      inboxChanges: { accountID, historyID, _ in
        deltaArgs.withLock { $0.append("\(accountID)@\(historyID)") }
        return GmailInboxSnapshot(
          accountID: "jon@example.com", historyID: "h2",
          messages: [Self.simpleMessage(id: "message-2", threadID: "thread-2", subject: "Reply")]
        )
      }
    )
    let ingestor = GmailInboxIngestor(client: client, now: { Date(timeIntervalSince1970: 1) })

    _ = try await ingestor.ingest(into: database)
    // Cursor advanced to h1 on the first commit; the account is canonicalized before it is stored.
    let firstCursor = try await database.read { db in try GmailSyncState.all.fetchAll(db) }
    expectNoDifference(firstCursor.map(\.accountID), ["jon@example.com"])
    expectNoDifference(firstCursor.map(\.historyID), ["h1"])

    _ = try await ingestor.ingest(into: database)

    // The full-Inbox list ran exactly once; the second read went through history.list with the
    // committed cursor, and the cursor advanced only after that delta committed.
    expectNoDifference(listCalls.withLock { $0 }, 1)
    expectNoDifference(deltaArgs.withLock { $0 }, ["jon@example.com@h1"])
    let secondCursor = try await database.read { db in try GmailSyncState.all.fetchAll(db) }
    expectNoDifference(secondCursor.map(\.historyID), ["h2"])
  }

  @Test("Partial commit: a per-message failure keeps the range and re-enters, without discarding its neighbours")
  func partialCommitPreservesCursorAndReEnters() async throws {
    let deltaArgs = Mutex<[String]>([])
    let client = GmailInboxClient(
      currentInbox: {
        GmailInboxSnapshot(
          accountID: "jon@example.com", historyID: "h1",
          messages: [Self.simpleMessage(id: "message-1", threadID: "thread-1", subject: "Clean")]
        )
      },
      inboxChanges: { _, historyID, _ in
        deltaArgs.withLock { $0.append(historyID) }
        return GmailInboxSnapshot(
          accountID: "jon@example.com", historyID: "h2",
          messages: [Self.simpleMessage(id: "message-2", threadID: "thread-2", subject: "Committed")],
          failures: [GmailInboxMessageFailure(messageID: "message-3", description: "Read failed.")]
        )
      }
    )
    let ingestor = GmailInboxIngestor(client: client, now: { Date(timeIntervalSince1970: 1) })

    // A clean first sync commits its cursor at h1.
    _ = try await ingestor.ingest(into: database)

    // The delta sync reads a good message alongside a failed one.
    let report = try await ingestor.ingest(into: database)

    // The good neighbour is committed even though the batch carried a failure.
    expectNoDifference(report.messageCount, 1)
    expectNoDifference(report.failures.map(\.messageID), ["message-3"])
    let committed = try await database.read { db in
      try ContentPiece.where { $0.title.eq("Committed") }.fetchCount(db)
    }
    expectNoDifference(committed, 1)

    // The cursor stays at h1 because the range did not fully commit, so the failure re-enters.
    let cursor = try await database.read { db in try GmailSyncState.all.fetchAll(db) }
    expectNoDifference(cursor.map(\.historyID), ["h1"])

    // A subsequent sync re-requests the same history range rather than advancing past the failure.
    _ = try await ingestor.ingest(into: database)
    expectNoDifference(deltaArgs.withLock { $0 }, ["h1", "h1"])
  }

  private static func simpleMessage(
    id: String, threadID: String, subject: String,
    category: GmailInboxCategory = .primary
  ) -> GmailInboxMessage {
    GmailInboxMessage(
      id: id, threadID: threadID,
      headers: [
        GmailInboxHeader(name: "From", value: "Sender <sender@example.com>"),
        GmailInboxHeader(name: "Subject", value: subject),
      ], inboxCategory: category
    )
  }

  private static func message(id: String, unread: Bool) -> GmailInboxMessage {
    GmailInboxMessage(
      id: id, threadID: "thread-\(id)",
      headers: [
        GmailInboxHeader(name: "From", value: "Sender <sender@example.com>"),
        GmailInboxHeader(name: "Subject", value: "Read state \(id)"),
      ],
      bodyPlainText: "An email body.", labelIDs: unread ? ["INBOX", "UNREAD"] : ["INBOX"]
    )
  }

  private enum TestReadStateError: Error { case offline }

  private var sampleSnapshot: GmailInboxSnapshot {
    GmailInboxSnapshot(
      accountID: "Jon@Example.com", historyID: "history-7", pageCount: 2,
      messages: [
        GmailInboxMessage(
          id: "message-1", threadID: "thread-1",
          headers: [
            GmailInboxHeader(name: "From", value: "Dispatch <letters@example.com>"),
            GmailInboxHeader(name: "Subject", value: "Inbox dispatch"),
            GmailInboxHeader(name: "Date", value: "Tue, 16 Sep 2026 10:00:00 -0400"),
            GmailInboxHeader(name: "Message-ID", value: "<rfc-1@example.com>"),
            GmailInboxHeader(name: "List-Unsubscribe", value: "<https://example.com/unsubscribe>"),
            GmailInboxHeader(name: "List-ID", value: "Letters <letters.example.com>"),
            GmailInboxHeader(name: "Precedence", value: "bulk"),
            GmailInboxHeader(name: "DKIM-Signature", value: "v=1; d=example.com; s=mail;"),
            GmailInboxHeader(name: "To", value: "jon@example.com, assistant@example.com"),
            GmailInboxHeader(name: "Cc", value: "copy@example.com"),
          ],
          bodyHTML: "<p>A readable <strong>email</strong> body.</p>"
        ),
      ]
    )
  }
}

private actor DeltaReadGate {
  private var waiters: [CheckedContinuation<Void, Never>] = []
  private var released = false

  func pause() async {
    if released { return }
    await withCheckedContinuation { waiters.append($0) }
  }

  func release() {
    released = true
    waiters.forEach { $0.resume() }
    waiters.removeAll()
  }
}

private actor DeltaWriteSignal {
  private var signaled = false
  private var waiters: [CheckedContinuation<Void, Never>] = []

  func signal() {
    signaled = true
    waiters.forEach { $0.resume() }
    waiters.removeAll()
  }

  func wait() async {
    if signaled { return }
    await withCheckedContinuation { waiters.append($0) }
  }
}

private actor DeltaReadCountSignal {
  private let expected: Int
  private var count = 0
  private var waiters: [CheckedContinuation<Void, Never>] = []

  init(expected: Int) { self.expected = expected }

  func signal() {
    count += 1
    guard count >= expected else { return }
    waiters.forEach { $0.resume() }
    waiters.removeAll()
  }

  func wait() async {
    if count >= expected { return }
    await withCheckedContinuation { waiters.append($0) }
  }
}
