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
    reportProgress = await publishReadProgress(snapshot, startedAt: readStarted, progress: reportProgress)

    // Each message gets its own durable write so a write failure can't discard its neighbours.
    for message in snapshot.messages {
      try Task.checkCancellation()
      let artifactID = makeUUID()
      let measurement = Mutex<MorningPrepWriteMeasurement?>(nil)
      do {
        let piece = try await measuredDatabaseWrite(to: database, clock: writeClock, record: { measured in
          measurement.withLock { $0 = measured }
        }) { db in
          let recorded = try Self.record(
            message: message, artifactID: artifactID, accountID: snapshot.accountID,
            acquiredAt: startedAt, namespace: namespace, in: db)
          let classified = try EmailTreatmentOperations.classify(emailContentPieceIDs: [recorded.id], in: db)
          return classified.first(where: { $0.id == recorded.id }) ?? recorded
        }
        if let measured = measurement.withLock({ $0 }) { writeBreakdown.withLock { $0.record(measured) } }
        pieces.append(piece)
        reportProgress.messagesWritten += 1
      } catch is CancellationError {
        if let measured = measurement.withLock({ $0 }) { writeBreakdown.withLock { $0.recordRollback(measured, messages: 1) } }
        reportProgress = await publishWriteProgress(writeBreakdown.withLock { $0 }, progress: reportProgress)
        throw CancellationError()
      } catch {
        if let measured = measurement.withLock({ $0 }) { writeBreakdown.withLock { $0.recordRollback(measured, messages: 1) } }
        failures.append(GmailInboxMessageFailure(messageID: message.id, description: error.localizedDescription))
        reportProgress.failures += 1
      }
      reportProgress = await publishWriteProgress(writeBreakdown.withLock { $0 }, progress: reportProgress)
    }
    try await reconcileUnlinkedArtifacts(in: database)
    if let treatmentProcessor {
      _ = try? await treatmentProcessor.process(emailContentPieceIDs: pieces.map(\.id), in: database)
    }
    failures.append(contentsOf: await Self.reconcileDepartures(in: snapshot, at: startedAt, database: database))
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
    return GmailInboxIngestReport(
      snapshot: GmailInboxSnapshot(accountID: snapshot.accountID, historyID: snapshot.historyID,
        pageCount: snapshot.pageCount, messages: snapshot.messages, failures: failures),
      contentPieces: pieces, progress: reportProgress)
  }

  private func publishWriteProgress(
    _ breakdown: MorningPrepWriteBreakdown, progress: GmailInboxProgress
  ) async -> GmailInboxProgress {
    var progress = progress
    progress.writeBreakdown = breakdown
    progress.writingSeconds = breakdown.writeWaitSeconds + breakdown.writeWorkSeconds + breakdown.writeReturnSeconds
    await self.progress?(progress)
    return progress
  }

  private func publishReadProgress(
    _ snapshot: GmailInboxSnapshot, startedAt: Double, progress: GmailInboxProgress
  ) async -> GmailInboxProgress {
    var progress = progress
    progress.changesSeen = snapshot.messages.count + snapshot.failures.count
    progress.fullReads = snapshot.messages.count
    progress.failures = snapshot.failures.count
    progress.readingSeconds = ProcessInfo.processInfo.systemUptime - startedAt
    await self.progress?(progress)
    return progress
  }
}

extension GmailInboxSnapshot {
  func withFailures(_ failures: [GmailInboxMessageFailure]) -> Self {
    Self(accountID: accountID, historyID: historyID, pageCount: pageCount,
      messages: messages, failures: failures, departedMessageIDs: departedMessageIDs)
  }
}
