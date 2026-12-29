import SQLiteData

enum GmailDispositionRecovery {
  static func entries(
    for ids: [ContentPiece.ID], operation: GmailDispositionOperation?, in database: any DatabaseWriter
  ) async -> [(ContentPiece.ID, GmailDispositionLogEntry)] {
    (try? await database.read { db in
      try ids.compactMap { id -> (ContentPiece.ID, GmailDispositionLogEntry)? in
        guard let entry = try GmailDispositionOperations.activeDisposition(forContentPieceID: id, in: db),
          entry.operation == operation else { return nil }
        return (id, entry)
      }
    }) ?? []
  }
}
