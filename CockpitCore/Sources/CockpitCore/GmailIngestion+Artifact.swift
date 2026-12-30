import Foundation
import SQLiteData

@Selection
struct GmailArtifactStreamLookup: Equatable, Sendable {
  let id: Artifact.ID
  let streamID: Stream.ID?
}

extension GmailInboxIngestor {
  static func recordArtifact(
    message: GmailInboxMessage, artifactID: UUID, providerID: String, accountID: String,
    pieceID: ContentPiece.ID, acquiredAt: Date, in db: Database
  ) throws {
    if message.labelIDs.contains("INBOX") {
      try TodayAttentionOperations.markReturned(providerID: providerID, at: acquiredAt, in: db)
    }
    let provenance = GmailArtifactProvenance.make(accountID: accountID, message: message)
    let provenanceJSON = String(data: try JSONEncoder().encode(provenance), encoding: .utf8)
    let matchedStreamID = try GmailStreamResolver.streamID(
      for: provenance, sender: message.sender, in: db)
    if let artifact = try (Artifact.where { $0.providerID.eq(providerID) }
      .select { GmailArtifactStreamLookup.Columns(id: $0.id, streamID: $0.streamID) }
      .fetchOne(db)) {
      // Provider IDs are account-scoped, so re-reads update the same Artifact even when a new
      // deterministic lookup now finds its Stream.
      try Artifact.find(artifact.id).update { row in
        row.providerIsUnread = #bind(message.labelIDs.contains("UNREAD"))
        row.providerProvenance = #bind(provenanceJSON)
        if artifact.streamID == nil, let matchedStreamID { row.streamID = #bind(matchedStreamID) }
      }.execute(db)
    } else {
      try Artifact.insert {
        Artifact.Draft(Artifact(
          id: artifactID, streamID: matchedStreamID, transport: .gmail,
          providerID: providerID, acquiredAt: acquiredAt, rawSourceText: message.sourceText,
          providerProvenance: provenanceJSON, providerIsUnread: message.labelIDs.contains("UNREAD"),
          contentPieceID: pieceID))
      }.execute(db)
    }
  }
}

extension GmailInboxIngestor {
  static func stableProviderID(accountID: String, messageID: String) -> String {
    "gmail:\(canonicalAccountID(accountID)):message:\(messageID)"
  }

  static func canonicalAccountID(_ accountID: String) -> String {
    accountID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
  }
}
