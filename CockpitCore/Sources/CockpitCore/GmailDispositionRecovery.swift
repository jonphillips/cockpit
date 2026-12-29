import SQLiteData

/// What became of a batch's unconfirmed messages by the time Jon taps Undo.
struct GmailDispositionRecovery: Sendable {
  /// A sync saw these leave the Inbox and logged them, so they can be reversed.
  var entries: [(ContentPiece.ID, GmailDispositionLogEntry)] = []
  /// Still unknown. A message with neither an entry nor an attempt never left the Inbox.
  var pendingIDs: [ContentPiece.ID] = []

  static func recover(
    _ ids: [ContentPiece.ID], operation: GmailDispositionOperation?, in database: any DatabaseWriter
  ) async -> Self {
    guard !ids.isEmpty else { return Self() }
    return (try? await database.read { db in
      var result = Self()
      for id in ids {
        if let entry = try GmailDispositionOperations.activeDisposition(forContentPieceID: id, in: db),
          entry.operation == operation {
          result.entries.append((id, entry))
        } else {
          let target = try GmailDispositionOperations.verifiedTarget(forContentPieceID: id, in: db)
          if try GmailDispositionAttempt.find(target.providerID).fetchOne(db) != nil { result.pendingIDs.append(id) }
        }
      }
      return result
    }) ?? Self(pendingIDs: ids)
  }
}
