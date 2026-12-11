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
    let clock = writeClock
    let calledAt = clock()
    let closureTimes = Mutex((started: Double?.none, ended: Double?.none))
    do {
      let result = try await database.write { db -> GmailDeltaWriteReport in
        closureTimes.withLock { $0.started = clock() }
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
        closureTimes.withLock { $0.ended = clock() }
        var updatedProgress = progress
        updatedProgress.failures += failures.count
        updatedProgress.messagesWritten += committedCount
        return GmailDeltaWriteReport(pieces: pieces, failures: failures, progress: updatedProgress)
      }
      let times = closureTimes.withLock { $0 }
      if let startedAt = times.started, let endedAt = times.ended {
        let measurement = MorningPrepWriteMeasurement.measure(
          writeCalledAt: calledAt, closureStartedAt: startedAt, closureEndedAt: endedAt, awaitReturnedAt: clock())
        var updated = result
        var breakdown = updated.progress.writeBreakdown ?? MorningPrepWriteBreakdown()
        breakdown.record(measurement)
        updated.progress.writeBreakdown = breakdown
        updated.progress.writingSeconds += measurement.totalSeconds
        return updated
      }
      return result
    } catch {
      var updatedProgress = progress
      let failures = writes.map { GmailInboxMessageFailure(messageID: $0.change.id, description: error.localizedDescription) }
      updatedProgress.failures += failures.count
      return .init(pieces: [], failures: failures, progress: updatedProgress)
    }
  }
}
