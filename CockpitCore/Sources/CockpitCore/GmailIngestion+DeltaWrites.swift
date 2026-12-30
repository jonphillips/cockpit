import Foundation
import SQLiteData
import Synchronization

struct GmailDeltaWriteReport: Sendable {
  var pieces: [ContentPiece]
  var failures: [GmailInboxMessageFailure]
  var progress: GmailInboxProgress
}

extension GmailInboxIngestor {
  func commitDeltaWrites(
    _ writes: [GmailDeltaReadResult], accountID: String, acquiredAt: Date, namespace: UUID,
    database: any DatabaseWriter, progress: GmailInboxProgress
  ) async -> GmailDeltaWriteReport {
    guard !writes.isEmpty else { return .init(pieces: [], failures: [], progress: progress) }
    let measurement = Mutex<MorningPrepWriteMeasurement?>(nil)
    do {
      let result = try await measuredDatabaseWrite(
        to: database, clock: writeClock, record: { value in measurement.withLock { $0 = value } }
      ) { db -> GmailDeltaWriteReport in
        var pieces: [ContentPiece] = []
        var failures: [GmailInboxMessageFailure] = []
        var committedCount = 0
        for write in writes {
          var pieceToAppend: ContentPiece?
          do {
            try db.inSavepoint {
              let providerID = Self.stableProviderID(accountID: accountID, messageID: write.change.id)
              if write.departed {
                try Self.clearDeparted(stableProviderID: providerID, at: acquiredAt, in: db)
              } else if let labels = write.labels, let artifactID = write.artifactID {
                try Self.updateLabels(labels, category: write.change.category, artifactID: artifactID, in: db)
                if labels.isInInbox {
                  try TodayAttentionOperations.markReturned(providerID: providerID, at: acquiredAt, in: db)
                }
              } else if let message = write.message, let artifactID = write.artifactID {
                let recorded = try Self.record(message: message, artifactID: artifactID,
                  accountID: accountID, acquiredAt: acquiredAt, namespace: namespace, in: db)
                let classified = try EmailTreatmentOperations.classify(emailContentPieceIDs: [recorded.id], in: db)
                pieceToAppend = classified.first(where: { $0.id == recorded.id }) ?? recorded
              }
              return .commit
            }
            if let pieceToAppend { pieces.append(pieceToAppend) }
            committedCount += 1
          } catch {
            failures.append(.init(messageID: write.change.id, description: error.localizedDescription))
          }
        }
        var updatedProgress = progress
        updatedProgress.failures += failures.count
        updatedProgress.messagesWritten += committedCount
        return GmailDeltaWriteReport(pieces: pieces, failures: failures, progress: updatedProgress)
      }
      guard let measurement = measurement.withLock({ $0 }) else { return result }
      var updated = result
      var breakdown = updated.progress.writeBreakdown ?? MorningPrepWriteBreakdown()
      breakdown.record(measurement)
      updated.progress.writeBreakdown = breakdown
      updated.progress.writingSeconds += measurement.totalSeconds
      return updated
    } catch {
      return failedDeltaWriteReport(error, writes: writes, measurement: measurement.withLock { $0 }, progress: progress)
    }
  }

  private func failedDeltaWriteReport(
    _ error: any Error, writes: [GmailDeltaReadResult], measurement: MorningPrepWriteMeasurement?,
    progress: GmailInboxProgress
  ) -> GmailDeltaWriteReport {
    var updated = progress
    if let measurement {
      var breakdown = updated.writeBreakdown ?? MorningPrepWriteBreakdown()
      breakdown.recordRollback(measurement, messages: writes.count)
      updated.writeBreakdown = breakdown
      updated.writingSeconds += measurement.totalSeconds
    }
    guard error is CancellationError || Task.isCancelled else {
      let failures = writes.map { GmailInboxMessageFailure(messageID: $0.change.id, description: error.localizedDescription) }
      updated.failures += failures.count
      return .init(pieces: [], failures: failures, progress: updated)
    }
    return .init(pieces: [], failures: [], progress: updated)
  }
}
