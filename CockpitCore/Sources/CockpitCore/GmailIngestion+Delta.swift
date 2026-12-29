import Foundation
import SQLiteData

struct GmailDeltaBatch: Sendable {
  var pieces: [ContentPiece]
  var failures: [GmailInboxMessageFailure]
  var progress: GmailInboxProgress
}

extension GmailInboxIngestor {
  static func writeBatches(_ writes: [GmailDeltaReadResult]) -> [[GmailDeltaReadResult]] {
    stride(from: 0, to: writes.count, by: maxMessagesPerCommit).map { start in
      Array(writes[start..<min(start + maxMessagesPerCommit, writes.count)])
    }
  }

  func ingestDelta(
    _ cursor: GmailSyncState, startedAt: Date, database: any DatabaseWriter
  ) async throws -> GmailInboxIngestReport {
    let listStarted = ProcessInfo.processInfo.systemUptime
    let promotionsSince = cursor.promotionsSince ?? startedAt
    let (changes, didResync) = try await loadChangeSet(cursor, promotionsSince: promotionsSince)
    var reportProgress = GmailInboxProgress()
    reportProgress.resyncedAfterExpiredCursor = didResync ? true : nil
    reportProgress.changesSeen = changes.changes.count
    reportProgress.failures = changes.failures.count
    reportProgress.listingSeconds = ProcessInfo.processInfo.systemUptime - listStarted
    await progress?(reportProgress)

    let providerIDs = changes.changes.map {
      GmailInboxIngestor.stableProviderID(accountID: changes.accountID, messageID: $0.id)
    }
    let held = try await database.read { db -> [String: UUID] in
      guard !providerIDs.isEmpty else { return [:] }
      let optionals: [String?] = providerIDs.map { $0 }
      let rows = try Artifact.where { $0.transport.eq(StreamTransport.gmail) && $0.providerID.in(optionals) }
        .select { GmailUnreadRefreshTarget.Columns(id: $0.id, providerID: $0.providerID) }
        .fetchAll(db)
      // Gmail Artifacts have no unique provider-ID constraint, so a duplicate keeps the first row.
      return Dictionary(rows.compactMap { row in
        guard let providerID = row.providerID else { return nil }
        return (providerID, row.id)
      }, uniquingKeysWith: { first, _ in first })
    }

    let acquiredAt = startedAt
    let batch = await processDeltaChanges(
      changes, held: held, initialProgress: reportProgress, acquiredAt: acquiredAt, database: database)
    try Task.checkCancellation()
    let pieces = batch.pieces
    var failures = batch.failures
    reportProgress = batch.progress

    let snapshot = GmailInboxSnapshot(
      accountID: changes.accountID, historyID: changes.historyID, pageCount: changes.pageCount,
      messages: [], failures: failures, departedMessageIDs: changes.departedMessageIDs)
    try await reconcileUnlinkedArtifacts(in: database)
    if let treatmentProcessor {
      _ = try? await treatmentProcessor.process(emailContentPieceIDs: pieces.map(\.id), in: database)
    }
    let departures = await reconcileDeltaDepartures(
      changes, snapshot: snapshot, didResync: didResync, at: acquiredAt, database: database)
    failures.append(contentsOf: departures.failures)
    reportProgress.labelsOnlyReads += departures.reads
    reportProgress.messagesWritten += departures.cleared
    reportProgress.failures += departures.failures.count
    if departures.reads > 0 || departures.cleared > 0 || !departures.failures.isEmpty {
      await progress?(reportProgress)
    }
    try Task.checkCancellation()
    var refreshedAt = cursor.readStateRefreshCompletedAt
    if refreshedAt == nil, let refreshUnreadStates = client.refreshUnreadStates {
      refreshedAt = await Self.refreshTodayUnreadState(using: refreshUnreadStates, at: acquiredAt, database: database)
    }
    try await Self.advanceCursorIfClean(
      snapshot: snapshot, failures: failures, at: acquiredAt,
      readStateRefreshCompletedAt: refreshedAt,
      promotionsSince: promotionsSince, clearExpiredAttempts: true, database: database)
    return GmailInboxIngestReport(
      snapshot: snapshot.withFailures(failures),
      contentPieces: pieces, progress: reportProgress)
  }

  private func reconcileDeltaDepartures(
    _ changes: GmailInboxChangeSet, snapshot: GmailInboxSnapshot, didResync: Bool,
    at date: Date, database: any DatabaseWriter
  ) async -> (reads: Int, cleared: Int, failures: [GmailInboxMessageFailure]) {
    var result: (reads: Int, cleared: Int, failures: [GmailInboxMessageFailure]) = (0, 0, [])
    if didResync || !changes.unlistedMessageIDs.isEmpty {
      result = await reconcileResyncDepartures(
        changes, at: date, database: database, unlistedOnly: !didResync)
    }
    result.failures.append(contentsOf: await Self.reconcileDepartures(in: snapshot, at: date, database: database))
    return result
  }

  private func loadChangeSet(
    _ cursor: GmailSyncState, promotionsSince: Date
  ) async throws -> (GmailInboxChangeSet, Bool) {
    do {
      return (try await client.inboxChangeSet(cursor.accountID, cursor.historyID, promotionsSince), false)
    } catch GmailInboxHistoryError.expiredCursor {
      return (try await client.inboxResync(cursor.accountID, promotionsSince), true)
    }
  }

  static func updateLabels(
    _ labels: GmailInboxLabels, category: GmailInboxCategory, artifactID: UUID, in db: Database
  ) throws {
    guard let artifact = try Artifact.find(artifactID).fetchOne(db) else { return }
    var provenance: GmailArtifactProvenance?
    if let text = artifact.providerProvenance, let data = text.data(using: .utf8) {
      provenance = try? JSONDecoder().decode(GmailArtifactProvenance.self, from: data)
    }
    provenance?.inboxCategory = category
    let encoded = try provenance.map { String(data: try JSONEncoder().encode($0), encoding: .utf8) }
    try Artifact.find(artifactID).update { row in
      row.providerIsUnread = #bind(labels.isUnread)
      if let encoded { row.providerProvenance = #bind(encoded) }
    }.execute(db)
  }

  static func clearDeparted(stableProviderID: String, at date: Date, in db: Database) throws {
    try TodayAttentionOperations.clearDeparted(providerIDs: [stableProviderID], at: date, in: db)
  }

  func processDeltaChanges(
    _ changes: GmailInboxChangeSet, held: [String: UUID], initialProgress: GmailInboxProgress,
    acquiredAt: Date, database: any DatabaseWriter,
    readLimit: Int = GmailInboxAPI.maxConcurrentMessageReads,
    waitForReadPumpBeforeProcessing: Bool = false
  ) async -> GmailDeltaBatch {
    var reportProgress = initialProgress
    var pieces: [ContentPiece] = []
    var failures = changes.failures
    let requests = Self.newestFirst(changes.changes).map { change in
      let providerID = Self.stableProviderID(accountID: changes.accountID, messageID: change.id)
      let artifactID = held[providerID]
      return GmailDeltaReadRequest(change: change, artifactID: artifactID,
        newArtifactID: artifactID == nil ? uuid() : nil)
    }
    let namespace = identityNamespace
    let accountID = changes.accountID
    let onProgress = progress
    let readClient = client
    let buffer = GmailDeltaReadBuffer()
    async let readPump: Void = Self.readDeltaContinuously(
      requests: requests, limit: readLimit, accountID: accountID, acquiredAt: acquiredAt,
      namespace: namespace, client: readClient, buffer: buffer)
    if waitForReadPumpBeforeProcessing { _ = await readPump }
    while !Task.isCancelled, let landed = await buffer.nextBatch() {
      // Completed reads not committed before cancellation are deliberately retried next run.
      guard !Task.isCancelled else { break }
      let readable = landed.filter { !$0.wasCancelled }
      let writes = readable.filter { $0.message != nil || $0.labels != nil || $0.departed }
      for batch in Self.writeBatches(writes) {
        guard !Task.isCancelled else { break }
        let committed = await commitDeltaWrites(batch, accountID: accountID,
          acquiredAt: acquiredAt, namespace: namespace, database: database, progress: reportProgress)
        pieces.append(contentsOf: committed.pieces)
        failures.append(contentsOf: committed.failures)
        reportProgress = committed.progress
      }
      for result in readable {
        if let failure = result.failure { failures.append(failure) }
        if result.isFullRead { reportProgress.fullReads += 1 } else { reportProgress.labelsOnlyReads += 1 }
        if result.failure != nil { reportProgress.failures += 1 }
        reportProgress.readingSeconds += result.readingSeconds
      }
      await onProgress?(reportProgress)
    }
    _ = await readPump
    return GmailDeltaBatch(pieces: pieces, failures: failures, progress: reportProgress)
  }

}
