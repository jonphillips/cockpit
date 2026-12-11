import Foundation
import SQLiteData
import Synchronization

extension GmailInboxIngestor {
  func ingestFullInbox(startedAt: Date, database: any DatabaseWriter) async throws -> GmailInboxIngestReport {
    let readStarted = ProcessInfo.processInfo.systemUptime
    let snapshot = try await Self.fetchSnapshot(using: client, cursor: nil, startedAt: startedAt)
    var pieces: [ContentPiece] = []
    var failures = snapshot.failures
    let namespace = identityNamespace
    let makeUUID = uuid
    var reportProgress = GmailInboxProgress()
    let writeClock = self.writeClock
    let writeBreakdown = Mutex(MorningPrepWriteBreakdown())
    reportProgress.changesSeen = snapshot.messages.count + snapshot.failures.count
    reportProgress.fullReads = snapshot.messages.count
    reportProgress.failures = snapshot.failures.count
    reportProgress.readingSeconds = ProcessInfo.processInfo.systemUptime - readStarted
    await progress?(reportProgress)

    // Each message gets its own durable write so a write failure can't discard its neighbours.
    for message in snapshot.messages {
      try Task.checkCancellation()
      let artifactID = makeUUID()
      do {
        let piece = try await measuredDatabaseWrite(to: database, clock: writeClock, record: { measurement in
          writeBreakdown.withLock { $0.record(measurement) }
        }) { db in
          let recorded = try Self.record(
            message: message, artifactID: artifactID, accountID: snapshot.accountID,
            acquiredAt: startedAt, namespace: namespace, in: db)
          let classified = try EmailTreatmentOperations.classify(emailContentPieceIDs: [recorded.id], in: db)
          return classified.first(where: { $0.id == recorded.id }) ?? recorded
        }
        pieces.append(piece)
        reportProgress.messagesWritten += 1
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        failures.append(GmailInboxMessageFailure(messageID: message.id, description: error.localizedDescription))
        reportProgress.failures += 1
      }
      let breakdown = writeBreakdown.withLock { $0 }
      reportProgress.writeBreakdown = breakdown
      reportProgress.writingSeconds = breakdown.writeWaitSeconds + breakdown.writeWorkSeconds + breakdown.writeReturnSeconds
      await progress?(reportProgress)
    }
    try await reconcileUnlinkedArtifacts(in: database)
    if let treatmentProcessor {
      _ = try? await treatmentProcessor.process(emailContentPieceIDs: pieces.map(\.id), in: database)
    }
    await Self.reconcileDepartures(in: snapshot, at: startedAt, database: database)
    let refreshedAt: Date?
    if let refreshUnreadStates = client.refreshUnreadStates {
      refreshedAt = await Self.refreshTodayUnreadState(
        using: refreshUnreadStates, at: startedAt, database: database)
    } else {
      refreshedAt = nil
    }
    try await Self.advanceCursorIfClean(
      snapshot: snapshot, failures: failures, at: startedAt,
      readStateRefreshCompletedAt: refreshedAt, promotionsSince: startedAt, database: database)
    let reportSnapshot = GmailInboxSnapshot(
      accountID: snapshot.accountID, historyID: snapshot.historyID, pageCount: snapshot.pageCount,
      messages: snapshot.messages, failures: failures)
    return GmailInboxIngestReport(snapshot: reportSnapshot, contentPieces: pieces, progress: reportProgress)
  }
}
