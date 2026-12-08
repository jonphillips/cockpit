import Foundation
import SQLiteData

/// Read-only routing and header facts for a Gmail-backed Reader piece.
public struct MessageInfo: Equatable, Identifiable, Sendable {
  public let contentPieceID: ContentPiece.ID
  public let explanation: RouteDecision
  public let section: ContentRole?
  public let senderName: String?
  public let senderAddress: String?
  public let listID: String?
  public let gmailCategory: GmailInboxCategory
  public let hasListUnsubscribe: Bool
  public let arrivedAt: Date

  public var id: ContentPiece.ID { contentPieceID }
  public var whySentence: String {
    messageInfoSentence(for: explanation, section: section ?? .forYou)
  }

  /// Loads the newest Gmail provenance and derives routing through CurationRouting's shared
  /// decision function. Legacy rows with no category retain Gmail's Primary interpretation.
  public static func load(for contentPieceID: ContentPiece.ID, in db: Database) throws -> Self? {
    guard let piece = try ContentPiece.find(contentPieceID).fetchOne(db) else { return nil }
    let artifacts = try Artifact
      .where { $0.contentPieceID.eq(contentPieceID) && $0.transport.eq(StreamTransport.gmail) }
      .order { $0.acquiredAt.desc() }
      .fetchAll(db)
    guard let newest = artifacts.first else { return nil }
    let provenance = newest.providerProvenance.flatMap { text in
      try? JSONDecoder().decode(GmailArtifactProvenance.self, from: Data(text.utf8))
    }
    let decision = try CurationRouting.explanation(for: contentPieceID, in: db)
    return Self(
      contentPieceID: contentPieceID,
      explanation: decision,
      section: decision.role,
      senderName: GmailHeaderParser.senderName(from: piece.creator ?? piece.publisher),
      senderAddress: provenance?.senderAddress,
      listID: provenance?.listID,
      gmailCategory: provenance?.inboxCategory ?? .primary,
      hasListUnsubscribe: provenance?.listUnsubscribe?.trimmedNonEmpty != nil,
      arrivedAt: ReceivedDate.resolve(
        publishedAt: piece.publishedAt,
        artifactAcquiredAt: newest.acquiredAt,
        createdAt: piece.createdAt
      )
    )
  }
}
