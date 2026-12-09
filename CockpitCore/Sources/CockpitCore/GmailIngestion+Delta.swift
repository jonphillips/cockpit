import Foundation
import SQLiteData

struct GmailDeltaReadResult: Sendable {
  let piece: ContentPiece?
  let failure: GmailInboxMessageFailure?
  let isFullRead: Bool
  /// A read the run's cancellation stopped. It isn't a read, a write, or a failure in the breakdown.
  var wasCancelled = false
  let readingSeconds: Double
  let writingSeconds: Double
}

struct GmailDeltaBatch: Sendable {
  var pieces: [ContentPiece]
  var failures: [GmailInboxMessageFailure]
  var progress: GmailInboxProgress
}

extension GmailInboxIngestor {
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
    let failures = batch.failures
    reportProgress = batch.progress

    let snapshot = GmailInboxSnapshot(
      accountID: changes.accountID, historyID: changes.historyID, pageCount: changes.pageCount,
      messages: [], failures: failures, departedMessageIDs: changes.departedMessageIDs)
    try await reconcileUnlinkedArtifacts(in: database)
    if let treatmentProcessor {
      _ = try? await treatmentProcessor.process(emailContentPieceIDs: pieces.map(\.id), in: database)
    }
    if didResync {
      let departures = await reconcileResyncDepartures(changes, at: acquiredAt, database: database)
      reportProgress.labelsOnlyReads += departures.reads
      reportProgress.messagesWritten += departures.cleared
      await progress?(reportProgress)
    } else {
      await Self.reconcileDepartures(in: snapshot, at: acquiredAt, database: database)
    }
    try Task.checkCancellation()
    var refreshedAt = cursor.readStateRefreshCompletedAt
    if refreshedAt == nil, let refreshUnreadStates = client.refreshUnreadStates {
      refreshedAt = await Self.refreshTodayUnreadState(using: refreshUnreadStates, at: acquiredAt, database: database)
    }
    try await Self.advanceCursorIfClean(
      snapshot: snapshot, failures: failures, at: acquiredAt,
      readStateRefreshCompletedAt: refreshedAt,
      promotionsSince: promotionsSince, database: database)
    return GmailInboxIngestReport(
      snapshot: snapshot, contentPieces: pieces, progress: reportProgress)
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
    acquiredAt: Date, database: any DatabaseWriter
  ) async -> GmailDeltaBatch {
    var reportProgress = initialProgress
    var pieces: [ContentPiece] = []
    var failures = changes.failures
    var iterator = Self.newestFirst(changes.changes).makeIterator()
    let namespace = identityNamespace
    let accountID = changes.accountID
    let readLimit = GmailInboxAPI.maxConcurrentMessageReads
    let onProgress = progress
    await withTaskGroup(of: GmailDeltaReadResult.self) { group in
      func add(_ change: GmailInboxChange) {
        let providerID = Self.stableProviderID(accountID: accountID, messageID: change.id)
        let artifactID = held[providerID]
        let newArtifactID = artifactID == nil ? self.uuid() : nil
        let client = self.client
        group.addTask {
          await Self.readAndWriteDelta(
            change, artifactID: artifactID, newArtifactID: newArtifactID,
            providerID: providerID, accountID: accountID, acquiredAt: acquiredAt,
            namespace: namespace, client: client, database: database)
        }
      }
      for _ in 0..<readLimit {
        guard let change = iterator.next() else { break }
        add(change)
      }
      while let result = await group.next() {
        if result.wasCancelled { continue }
        if let piece = result.piece { pieces.append(piece) }
        if let failure = result.failure { failures.append(failure) }
        if result.isFullRead { reportProgress.fullReads += 1 } else { reportProgress.labelsOnlyReads += 1 }
        if result.piece != nil || (result.failure == nil && result.writingSeconds > 0) {
          reportProgress.messagesWritten += 1
        }
        if result.failure != nil { reportProgress.failures += 1 }
        reportProgress.readingSeconds += result.readingSeconds
        reportProgress.writingSeconds += result.writingSeconds
        await onProgress?(reportProgress)
        // A cancelled run stops queuing reads; the next run covers the rest of the range.
        if !Task.isCancelled, let change = iterator.next() { add(change) }
      }
    }
    return GmailDeltaBatch(pieces: pieces, failures: failures, progress: reportProgress)
  }

  static func newestFirst(_ changes: [GmailInboxChange]) -> [GmailInboxChange] {
    Array(changes.reversed())
  }

  static func readAndWriteDelta(
    _ change: GmailInboxChange, artifactID: UUID?, newArtifactID: UUID?,
    providerID: String, accountID: String, acquiredAt: Date, namespace: UUID,
    client: GmailInboxClient, database: any DatabaseWriter
  ) async -> GmailDeltaReadResult {
    let isFullRead = artifactID == nil
    let readStarted = ProcessInfo.processInfo.systemUptime
    do {
      if let artifactID {
        let labels = try await client.readLabels(change.id)
        let reading = ProcessInfo.processInfo.systemUptime - readStarted
        try Task.checkCancellation()
        let writeStarted = ProcessInfo.processInfo.systemUptime
        try await database.write { db in
          try updateLabels(labels, category: change.category, artifactID: artifactID, in: db)
        }
        return GmailDeltaReadResult(
          piece: nil, failure: nil, isFullRead: false, readingSeconds: reading,
          writingSeconds: ProcessInfo.processInfo.systemUptime - writeStarted)
      }
      let message = try await client.readMessage(change.id, change.category)
      let reading = ProcessInfo.processInfo.systemUptime - readStarted
      try Task.checkCancellation()
      guard let newArtifactID else { throw GmailInboxClientError.unsupportedIncrementalRead }
      let writeStarted = ProcessInfo.processInfo.systemUptime
      let piece = try await database.write { db in
        let recorded = try record(
          message: message, artifactID: newArtifactID, accountID: accountID,
          acquiredAt: acquiredAt, namespace: namespace, in: db)
        let classified = try EmailTreatmentOperations.classify(emailContentPieceIDs: [recorded.id], in: db)
        return classified.first(where: { $0.id == recorded.id }) ?? recorded
      }
      return GmailDeltaReadResult(
        piece: piece, failure: nil, isFullRead: true, readingSeconds: reading,
        writingSeconds: ProcessInfo.processInfo.systemUptime - writeStarted)
    } catch let error where error is CancellationError || Task.isCancelled {
      // URLSession reports a cancelled request as `URLError.cancelled`, not `CancellationError`.
      return GmailDeltaReadResult(
        piece: nil, failure: nil, isFullRead: isFullRead, wasCancelled: true,
        readingSeconds: ProcessInfo.processInfo.systemUptime - readStarted, writingSeconds: 0)
    } catch let error as GmailInboxError where error.status == 404 {
      if artifactID != nil {
        try? await database.write { db in try clearDeparted(stableProviderID: providerID, at: acquiredAt, in: db) }
      }
      return GmailDeltaReadResult(
        piece: nil, failure: nil, isFullRead: isFullRead,
        readingSeconds: ProcessInfo.processInfo.systemUptime - readStarted, writingSeconds: 0)
    } catch {
      return GmailDeltaReadResult(
        piece: nil,
        failure: GmailInboxMessageFailure(messageID: change.id, description: error.localizedDescription),
        isFullRead: isFullRead,
        readingSeconds: ProcessInfo.processInfo.systemUptime - readStarted, writingSeconds: 0)
    }
  }
}
