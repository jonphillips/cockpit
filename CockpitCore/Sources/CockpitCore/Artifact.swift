import Foundation
import SQLiteData

@Table("artifacts")
public struct Artifact: Codable, Equatable, Identifiable, Sendable {
  public let id: UUID
  public var streamID: Stream.ID?
  public var transport: StreamTransport
  public var providerID: String?
  public var canonicalURL: String?
  public var acquiredAt: Date
  public var payloadRef: String?
  public var rawSourceText: String?
  /// Device-local, provider-specific evidence needed to explain later treatment. Gmail stores the
  /// raw classification headers and message/thread/account identifiers here; it is deliberately
  /// not a new cross-provider entity or a synced field.
  public var providerProvenance: String?
  /// Device-local mirror of Gmail's UNREAD label. This changes with provider state, so it is kept
  /// separate from immutable ingest provenance. Nil means unknown or a non-Gmail transport.
  public var providerIsUnread: Bool?
  public var contentPieceID: ContentPiece.ID?

  public init(
    id: UUID,
    streamID: Stream.ID? = nil,
    transport: StreamTransport,
    providerID: String? = nil,
    canonicalURL: String? = nil,
    acquiredAt: Date,
    payloadRef: String? = nil,
    rawSourceText: String? = nil,
    providerProvenance: String? = nil,
    providerIsUnread: Bool? = nil,
    contentPieceID: ContentPiece.ID? = nil
  ) {
    self.id = id
    self.streamID = streamID
    self.transport = transport
    self.providerID = providerID
    self.canonicalURL = canonicalURL
    self.acquiredAt = acquiredAt
    self.payloadRef = payloadRef
    self.rawSourceText = rawSourceText
    self.providerProvenance = providerProvenance
    self.providerIsUnread = providerIsUnread
    self.contentPieceID = contentPieceID
  }
}

extension Artifact {
  /// The pieces a source delivered to this device. A kept web page is a capture, not an acquisition:
  /// it never makes a piece judgeable or changes what a carried piece is carried as.
  static func acquiredContentPieceIDs(in db: Database) throws -> Set<ContentPiece.ID> {
    Set(try Artifact.where { $0.transport.neq(StreamTransport.web) }
      .select(\.contentPieceID).fetchAll(db).compactMap { $0 })
  }

  /// The pieces Jon kept before any source delivered them here. A kept page never enters an Edition,
  /// including when a Stream turns up with the same address afterwards. Captures stay on the device that
  /// made them, so a page kept on another device is known here by its Library membership.
  static func keptFirstContentPieceIDs(in db: Database) throws -> Set<ContentPiece.ID> {
    var keptAt: [ContentPiece.ID: Date] = [:]
    for membership in try LibraryMembership.fetchAll(db) {
      keptAt[membership.contentPieceID] = membership.addedAt
    }
    let captures = try Artifact.where { $0.transport.eq(StreamTransport.web) }
      .select { ($0.contentPieceID, $0.acquiredAt) }.fetchAll(db)
    for case let (piece?, date) in captures { keptAt[piece] = Swift.min(date, keptAt[piece] ?? date) }
    guard !keptAt.isEmpty else { return [] }
    var deliveredAt: [ContentPiece.ID: Date] = [:]
    let deliveries = try Artifact.where { $0.transport.neq(StreamTransport.web) }
      .select { ($0.contentPieceID, $0.acquiredAt) }.fetchAll(db)
    for case let (piece?, date) in deliveries { deliveredAt[piece] = Swift.min(date, deliveredAt[piece] ?? date) }
    return Set(keptAt.filter { piece, date in deliveredAt[piece].map { $0 > date } ?? true }.keys)
  }
}

/// The fields used by screen and routing reads. Keeping this selection separate prevents a fetch
/// from materializing `rawSourceText` or `payloadRef` for every artifact.
@Selection
struct ArtifactScreenRead: Equatable, Sendable {
  let id: Artifact.ID
  let streamID: Stream.ID?
  let transport: StreamTransport
  let providerID: String?
  let canonicalURL: String?
  let acquiredAt: Date
  let providerIsUnread: Bool?
  let contentPieceID: ContentPiece.ID?
  let providerProvenance: String?
}

extension ArtifactScreenRead {
  static func fetchAll(_ db: Database) throws -> [Self] {
    try Artifact.all.select { artifact in
      Self.Columns(
        id: artifact.id, streamID: artifact.streamID, transport: artifact.transport,
        providerID: artifact.providerID, canonicalURL: artifact.canonicalURL,
        acquiredAt: artifact.acquiredAt, providerIsUnread: artifact.providerIsUnread,
        contentPieceID: artifact.contentPieceID, providerProvenance: artifact.providerProvenance)
    }.fetchAll(db)
  }

  static func fetch(contentPieceID: ContentPiece.ID, in db: Database) throws -> [Self] {
    try Artifact.where { $0.contentPieceID.eq(contentPieceID) }.select { artifact in
      Self.Columns(
        id: artifact.id, streamID: artifact.streamID, transport: artifact.transport,
        providerID: artifact.providerID, canonicalURL: artifact.canonicalURL,
        acquiredAt: artifact.acquiredAt, providerIsUnread: artifact.providerIsUnread,
        contentPieceID: artifact.contentPieceID, providerProvenance: artifact.providerProvenance)
    }.fetchAll(db)
  }
}
