import Foundation
import SQLiteData

/// The persisted, role-organized projection for Today. Its query reaches Gmail-backed email that
/// has not been explicitly cleared in Cockpit; there is no Gmail client on this path. Content role
/// is resolved from the same locator routing used by Stream membership, so transport remains an
/// acquisition detail rather than a surface section.
public struct TodayRequest: CockpitFetchKeyRequest {
  @Selection
  public struct Row: Equatable, Identifiable, Sendable {
    public let id: ContentPiece.ID
    public let title: String
    public let creator: String?
    public let publisher: String
    public let summary: String?
    public let treatmentSummary: String?
    public let grabBagItemsJSON: String?
    public let treatment: EmailTreatment
    public let isTransactionalCorrection: Bool
    public let isUnread: Bool
    public let role: ContentRole
    public let publishedAt: Date?
    public let acquiredAt: Date

    public var arrivedAt: Date {
      ReceivedDate.resolve(publishedAt: publishedAt, artifactAcquiredAt: acquiredAt, createdAt: acquiredAt)
    }
    public var sender: String { SenderDisplayName.make(from: creator ?? publisher) }
    public var senderHeader: String { creator ?? publisher }
    public var senderKey: String? { GmailHeaderParser.senderKey(from: senderHeader) }

    public var grabBagItems: [GrabBagItem] {
      guard let grabBagItemsJSON,
        let data = grabBagItemsJSON.data(using: .utf8),
        let items = try? JSONDecoder().decode([GrabBagItem].self, from: data)
      else { return [] }
      return items
    }
  }

  public struct Value: Equatable, Sendable {
    public var rows: [Row] = []
    public init() {}
  }

  public init() {}

  public func fetch(_ db: Database) throws -> Value {
    let artifacts = try ArtifactScreenRead.fetchAll(db)
    return try fetch(db, artifacts: artifacts)
  }

  func fetch(_ db: Database, artifacts: [ArtifactScreenRead]) throws -> Value {
    let gmailArtifacts = artifacts.filter { $0.transport == .gmail }
    let routing = try CurationRouting.snapshot(in: db, artifacts: artifacts)
    let clearedContentPieceIDs = Set(try TodayAttention.all.fetchAll(db).filter { $0.reason != .returned }.map(\.contentPieceID))
    // A message archived or trashed from Cockpit leaves Today at once, without waiting for the next
    // Gmail sync to observe the departure. The disposition barrier already performed the provider
    // write and logged this un-reversed entry; excluding it here is the visible half. Undo reverses
    // the log entry, which drops the provider id from this set and returns the row to Today.
    let disposedProviderIDs = Set(
      try GmailDispositionLogEntry.where { $0.reversedAt.is(nil) }.fetchAll(db).map(\.providerID))
    let disposedContentPieceIDs = Set(
      gmailArtifacts.compactMap { artifact -> ContentPiece.ID? in
        guard let providerID = artifact.providerID, disposedProviderIDs.contains(providerID),
          let contentPieceID = artifact.contentPieceID
        else { return nil }
        return contentPieceID
      })
    let detailsByContentPieceID = Dictionary(
      uniqueKeysWithValues: try EmailTreatmentDetails.all.fetchAll(db).map { ($0.contentPieceID, $0) })
    let transactionalCorrectionSenders = Set(try EmailSenderTreatmentOverride
      .where { $0.treatment.eq(EmailTreatment.transactional) }
      .select { $0.senderKey }
      .fetchAll(db))
    var acquiredAtByContentPieceID: [ContentPiece.ID: Date] = [:]
    var unreadContentPieceIDs = Set<ContentPiece.ID>()
    for artifact in gmailArtifacts {
      guard let contentPieceID = artifact.contentPieceID else { continue }
      if artifact.transport == .gmail, artifact.providerIsUnread == true {
        unreadContentPieceIDs.insert(contentPieceID)
      }
      if let existing = acquiredAtByContentPieceID[contentPieceID] {
        acquiredAtByContentPieceID[contentPieceID] = max(existing, artifact.acquiredAt)
      } else {
        acquiredAtByContentPieceID[contentPieceID] = artifact.acquiredAt
      }
    }

    var value = Value()
    // Keep the email predicate in SQL. Today reloads repeatedly and must not scan Library's entire
    // ContentPiece corpus merely to discard non-email rows in Swift.
    value.rows = try ContentPiece.where { $0.kind.eq(ContentKind.email) }.fetchAll(db).compactMap { piece in
      guard let treatment = piece.emailTreatment,
        !routing.mutedContentPieceIDs.contains(piece.id),
        !clearedContentPieceIDs.contains(piece.id),
        !disposedContentPieceIDs.contains(piece.id),
        let acquiredAt = acquiredAtByContentPieceID[piece.id]
      else { return nil }
      let sender = piece.creator ?? piece.publisher
      let senderKey = GmailHeaderParser.senderKey(from: sender)
      let isTransactionalCorrection = senderKey.map(transactionalCorrectionSenders.contains) ?? false
      let role = routing.role(for: piece.id) ?? .forYou
      return Row(
        id: piece.id, title: piece.title, creator: piece.creator, publisher: piece.publisher,
        summary: piece.summary,
        treatmentSummary: detailsByContentPieceID[piece.id]?.offerSummary,
        grabBagItemsJSON: detailsByContentPieceID[piece.id]?.grabBagItems,
        treatment: treatment, isTransactionalCorrection: isTransactionalCorrection,
        isUnread: unreadContentPieceIDs.contains(piece.id),
        role: role, publishedAt: piece.publishedAt, acquiredAt: acquiredAt)
    }
    value.rows.sort {
      if $0.arrivedAt != $1.arrivedAt { return $0.arrivedAt > $1.arrivedAt }
      return $0.id.uuidString < $1.id.uuidString
    }
    return value
  }
}
