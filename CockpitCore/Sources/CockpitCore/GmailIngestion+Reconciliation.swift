import Foundation
import SQLiteData

extension GmailInboxIngestor {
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
        var departedIDs: [ContentPiece.ID] = []
        var active: [String] = []
        if unlistedOnly {
          departedIDs = try TodayAttention.all.fetchAll(db).filter { $0.reason == .departed }.map(\.contentPieceID)
          active = try GmailDispositionLogEntry.where { $0.reversedAt.is(nil) }.fetchAll(db).map(\.providerID)
        }
        let pending = try GmailDispositionAttempt.all.fetchAll(db).map(\.providerID) + active
        let pendingIDs = Set(pending.filter { $0.hasPrefix(accountPrefix) })
        let optionalIDs: [ContentPiece.ID?] = (Array(todayIDs) + departedIDs).map { $0 }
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
