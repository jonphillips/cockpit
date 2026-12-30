import Dependencies
import Foundation
import SQLiteData

public struct GmailInboxIngestor {
  /// Ten messages is the maximum slice that stays well below Mail's 12-second share: the observed
  /// full-table lookup cost was about 0.27 seconds per message (10 × 0.27 = 2.7 seconds).
  static let maxMessagesPerCommit = 10
  @Dependency(\.uuid) var uuid

  public let client: GmailInboxClient
  public let identityNamespace: UUID
  public let now: @Sendable () -> Date
  /// S8 processing is opt-in at this boundary so S4's read-only ingest remains independently
  /// testable and callers can surface a model failure without treating it as a Gmail failure.
  public let treatmentProcessor: EmailTreatmentProcessor?
  public let progress: (@Sendable (GmailInboxProgress) async -> Void)?
  let writeClock: @Sendable () -> Double

  public init(
    client: GmailInboxClient,
    identityNamespace: UUID = ContentIdentity.cockpitNamespace,
    now: @escaping @Sendable () -> Date = Date.init,
    treatmentProcessor: EmailTreatmentProcessor? = nil,
    progress: (@Sendable (GmailInboxProgress) async -> Void)? = nil,
    writeClock: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }
  ) {
    self.client = client
    self.identityNamespace = identityNamespace
    self.now = now
    self.treatmentProcessor = treatmentProcessor
    self.progress = progress
    self.writeClock = writeClock
  }

  @discardableResult
  public func ingest(into database: any DatabaseWriter) async throws -> GmailInboxIngestReport {
    try Task.checkCancellation()
    try await EmailTreatmentOperations.applyCorrectionsIfNeeded(to: database)
    let syncStartedAt = now()
    let savedCursor = try await database.read { db in
      try GmailSyncState.all.fetchAll(db).first
    }
    if let savedCursor { return try await ingestDelta(savedCursor, startedAt: syncStartedAt, database: database) }
    return try await ingestFullInbox(startedAt: syncStartedAt, database: database)
  }
}


extension GmailInboxIngestor {
  func reconcileUnlinkedArtifacts(in database: any DatabaseWriter) async throws {
    try await database.write { db in
      let linked = try GmailStreamResolver.linkUnresolvedArtifacts(in: db)
      _ = try EmailTreatmentOperations.classify(emailContentPieceIDs: linked, in: db)
    }
  }

  func reconcileResyncDepartures(
    _ changes: GmailInboxChangeSet, at date: Date, database: any DatabaseWriter,
    unlistedOnly: Bool = false
  ) async -> (reads: Int, cleared: Int, failures: [GmailInboxMessageFailure]) {
    let listed = Set(changes.changes.map { Self.stableProviderID(accountID: changes.accountID, messageID: $0.id) })
    let unlisted = Set(changes.unlistedMessageIDs.map { Self.stableProviderID(accountID: changes.accountID, messageID: $0) })
    // Only this account's mail: another account's message would read as a 404 here.
    let accountPrefix = Self.stableProviderID(accountID: changes.accountID, messageID: "")
    let targets: [(Artifact.ID, String, String)]
    do {
      targets = try await database.read { db in
        let todayIDs = Set(try TodayRequest().fetch(db).rows.map(\.id))
        let pending = try GmailDispositionAttempt.all.fetchAll(db).map(\.providerID)
        let pendingIDs = Set(pending.filter { $0.hasPrefix(accountPrefix) })
        let optionalIDs: [ContentPiece.ID?] = todayIDs.map { $0 }
        guard !optionalIDs.isEmpty || !pendingIDs.isEmpty else { return [] }
        return try Artifact.where {
          $0.transport.eq(StreamTransport.gmail)
            && ($0.contentPieceID.in(optionalIDs) || $0.providerID.in(pending.map { Optional($0) }))
        }.select { GmailUnreadRefreshTarget.Columns(id: $0.id, providerID: $0.providerID) }
          .fetchAll(db).compactMap { row in
            guard let providerID = row.providerID, providerID.hasPrefix(accountPrefix),
              !listed.contains(providerID), !unlistedOnly || unlisted.contains(providerID),
              let messageID = GmailReadStateService.messageID(from: providerID) else { return nil }
            return (row.id, providerID, messageID)
          }
      }
    } catch {
      return (0, 0, [.init(messageID: "departure-list", description: error.localizedDescription)])
    }
    var reads = 0
    var cleared = 0
    var failures: [GmailInboxMessageFailure] = []
    for (artifactID, providerID, messageID) in targets {
      if Task.isCancelled { break }
      do {
        let labels: GmailInboxLabels?
        do {
          labels = try await client.readLabels(messageID)
          reads += 1
        } catch let error as GmailInboxError where error.status == 404 {
          reads += 1
          labels = nil
        }
        if let labels, labels.isInInbox {
          try await database.write { db in
            try Artifact.find(artifactID).update { $0.providerIsUnread = #bind(labels.isUnread) }.execute(db)
            try TodayAttentionOperations.markReturned(providerID: providerID, at: date, in: db)
          }
        } else {
          cleared += try await database.write { db in
            try TodayAttentionOperations.clearDeparted(providerIDs: [providerID], at: date, in: db)
          }
        }
      } catch {
        failures.append(.init(messageID: messageID, description: error.localizedDescription))
      }
    }
    return (reads, cleared, failures)
  }
}

extension GmailInboxIngestor {
  @Selection
  struct GmailUnreadRefreshTarget: Equatable, Sendable {
    let id: Artifact.ID
    let providerID: String?
  }

  /// Advances the history cursor — itself a committed local write — only after every message in the
  /// range is durable. Keeping the old cursor on even one failure makes the next history request retry
  /// that message without inventing a parallel retry queue.
  static func advanceCursorIfClean(
    snapshot: GmailInboxSnapshot, failures: [GmailInboxMessageFailure], at date: Date,
    readStateRefreshCompletedAt: Date?,
    promotionsSince: Date,
    clearExpiredAttempts: Bool = false,
    database: any DatabaseWriter
  ) async throws {
    guard failures.isEmpty, let historyID = snapshot.historyID else { return }
    let accountID = canonicalAccountID(snapshot.accountID)
    try await database.write { db in
      if clearExpiredAttempts {
        let cutoff = date.addingTimeInterval(-600)
        let prefix = "gmail:\(accountID):message:"
        try #sql("DELETE FROM gmailDispositionAttempts WHERE substr(providerID, 1, length(\(bind: prefix))) = \(bind: prefix) AND attemptedAt < \(bind: cutoff)").execute(db)
      }
      try GmailSyncState.upsert {
        GmailSyncState.Draft(
          GmailSyncState(
            accountID: accountID, historyID: historyID, updatedAt: date,
            readStateRefreshCompletedAt: readStateRefreshCompletedAt,
            promotionsSince: promotionsSince)
        )
      }.execute(db)
    }
  }

  /// Backfills the mirror only for messages in the current Today projection. A deleted Gmail message
  /// is omitted by the client; other failures leave the completion marker unset for a natural retry.
  static func refreshTodayUnreadState(
    using refresh: @Sendable ([String]) async throws -> [String: Bool],
    at date: Date,
    database: any DatabaseWriter
  ) async -> Date? {
    do {
      let targets = try await database.read { db -> [(Artifact.ID, String)] in
        let todayIDs = Set(try TodayRequest().fetch(db).rows.map(\.id))
        guard !todayIDs.isEmpty else { return [] }
        let optionalTodayIDs: [ContentPiece.ID?] = todayIDs.map { $0 }
        return try Artifact
          .where {
            $0.transport.eq(StreamTransport.gmail) && $0.providerIsUnread.is(nil)
              && $0.contentPieceID.in(optionalTodayIDs)
          }
          .select { GmailUnreadRefreshTarget.Columns(id: $0.id, providerID: $0.providerID) }
          .fetchAll(db)
          .compactMap { target in
            guard let messageID = GmailReadStateService.messageID(from: target.providerID) else {
              return nil
            }
            return (target.id, messageID)
          }
      }
      let messageIDs = Array(Set(targets.map(\.1)))
      guard !messageIDs.isEmpty else { return date }
      let states = try await refresh(messageIDs)
      try await database.write { db in
        for (artifactID, messageID) in targets {
          guard let isUnread = states[messageID] else { continue }
          try Artifact.find(artifactID).update { $0.providerIsUnread = #bind(isUnread) }.execute(db)
        }
      }
      return date
    } catch {
      return nil
    }
  }

  /// Reconciles Gmail-side departures: any Primary message that left the Inbox since the cursor
  /// (archived/trashed/re-categorized in Gmail) is cleared from Today, so the surface reflects the
  /// provider instead of growing without bound. Idempotent, and it clears Today attention only. A write
  /// that fails is returned so the cursor holds: Gmail doesn't repeat a departure once it moves.
  static func reconcileDepartures(
    in snapshot: GmailInboxSnapshot, at date: Date, database: any DatabaseWriter
  ) async -> [GmailInboxMessageFailure] {
    guard !snapshot.departedMessageIDs.isEmpty else { return [] }
    let providerIDs = snapshot.departedMessageIDs.map {
      stableProviderID(accountID: snapshot.accountID, messageID: $0)
    }
    do {
      _ = try await database.write { db in
        try TodayAttentionOperations.clearDeparted(providerIDs: providerIDs, at: date, in: db)
      }
      return []
    } catch {
      return snapshot.departedMessageIDs.map { .init(messageID: $0, description: error.localizedDescription) }
    }
  }

  static func record(
    message: GmailInboxMessage,
    artifactID: UUID,
    accountID: String,
    acquiredAt: Date,
    namespace: UUID,
    in db: Database
  ) throws -> ContentPiece {
    let providerID = stableProviderID(accountID: accountID, messageID: message.id)
    let existingID = ContentIdentity.derive(
      for: ContentIdentityInput(
        providerStableID: providerID,
        title: message.subject,
        publisher: message.sender,
        publishedAt: message.date
      ),
      namespace: namespace
    )
    let existing = try ContentPiece.find(existingID).fetchOne(db)
    let piece = ContentPiece(
      id: existingID,
      kind: .email,
      title: message.subject,
      creator: message.sender,
      publisher: message.sender,
      publishedAt: message.date ?? existing?.publishedAt,
      canonicalURL: nil,
      summary: existing?.summary,
      subjects: existing?.subjects,
      isSubstantivePrimary: existing?.isSubstantivePrimary,
      isSubstantivePrimaryCorrected: existing?.isSubstantivePrimaryCorrected ?? false,
      bodyCompleteness: BodyCompletenessDetector.detect(normalizedText: message.normalizedText)
        ?? existing?.bodyCompleteness,
      emailTreatment: existing?.emailTreatment,
      emailTransactionalKind: existing?.emailTransactionalKind,
      createdAt: existing?.createdAt ?? acquiredAt
    )
    try ContentPiece.upsert { ContentPiece.Draft(piece) }.execute(db)
    if let text = message.normalizedText {
      try NormalizedTextOperations.store(text, for: piece.id, in: db)
    }
    try NormalizedTextOperations.supplyLibraryTextIfMissing(for: piece.id, in: db)

    try Self.recordArtifact(
      message: message, artifactID: artifactID, providerID: providerID, accountID: accountID,
      pieceID: piece.id, acquiredAt: acquiredAt, in: db)
    return piece
  }
}
