import Foundation
import SQLiteData

/// A user-authored correction to the deterministic Gmail treatment default. This narrow table is
/// intentionally not a sender reputation store: nothing writes it except an explicit correction.
@Table("emailSenderTreatmentOverrides")
public struct EmailSenderTreatmentOverride: Codable, Equatable, Identifiable, Sendable {
  public let id: UUID
  public let senderKey: String
  public var treatment: EmailTreatment
  public static func id(for key: String) -> UUID { SettingIdentity.id("emailSenderTreatmentOverrides", key) }

  public init(senderKey: String, treatment: EmailTreatment) {
    self.id = Self.id(for: senderKey)
    self.senderKey = senderKey
    self.treatment = treatment
  }
}

@Selection
struct GmailTreatmentArtifactLookup: Equatable, Sendable {
  let streamID: Stream.ID?
  let providerProvenance: String?
}

/// Deterministic classifier for S5's treatment hierarchy. It only routes mail: it does not score,
/// suppress, archive, or otherwise mutate the Gmail provider.
public enum EmailTreatmentOperations {
  public enum Failure: Error, Equatable, Sendable {
    case emptySender
  }

  /// Reclassifies the supplied Gmail ContentPieces from their retained S4 Artifact provenance.
  /// The returned values include the persisted tag, making it safe for an ingest report to expose
  /// the just-classified pieces without a second transaction.
  @discardableResult
  public static func classify(
    emailContentPieceIDs: some Sequence<ContentPiece.ID>, in db: Database
  ) throws -> [ContentPiece] {
    let uniqueIDs = Array(Set(emailContentPieceIDs)).sorted { $0.uuidString < $1.uuidString }
    return try uniqueIDs.compactMap { id in
      guard let piece = try ContentPiece.find(id).fetchOne(db), piece.kind == .email,
        let artifact = try (Artifact
          .where { $0.contentPieceID.eq(id) && $0.transport.eq(StreamTransport.gmail) }
          .order { $0.acquiredAt.desc() }
          .select { GmailTreatmentArtifactLookup.Columns(streamID: $0.streamID, providerProvenance: $0.providerProvenance) }
          .fetchOne(db))
      else { return nil }

      let provenance = artifact.providerProvenance.flatMap {
        try? JSONDecoder().decode(GmailArtifactProvenance.self, from: Data($0.utf8))
      }
      let senderKey = GmailHeaderParser.senderKey(from: piece.creator ?? piece.publisher)
      let override = try senderKey.flatMap { key in
        try EmailSenderTreatmentOverride.find(EmailSenderTreatmentOverride.id(for: key)).fetchOne(db)
      }
      let stream = try artifact.streamID.flatMap { id in try Stream.find(id).fetchOne(db) }
      let classification = EmailTreatmentClassifier.classify(
        piece: piece, provenance: provenance, stream: stream, override: override)

      if piece.emailTreatment != classification.treatment
        || piece.emailTransactionalKind != classification.transactionalKind
      {
        try ContentPiece.find(id).update {
          $0.emailTreatment = #bind(classification.treatment)
          $0.emailTransactionalKind = #bind(classification.transactionalKind)
        }.execute(db)
      }
      return try ContentPiece.find(id).fetchOne(db)
    }
  }

  /// Re-runs classification after a new explicit correction or an intentional reconsideration.
  /// It never creates sender overrides, so a default cannot silently become learned state.
  @discardableResult
  public static func reclassifyAll(in db: Database) throws -> [ContentPiece] {
    let ids = try Artifact.where { $0.transport.eq(StreamTransport.gmail) }
      .select { $0.contentPieceID }
      .fetchAll(db)
      .compactMap { $0 }
    return try classify(emailContentPieceIDs: ids, in: db)
  }

  /// Applies the current deterministic detector revision once. The caller wraps this operation in
  /// a database write transaction so classification and the revision marker commit atomically.
  @discardableResult
  public static func applyClassifierRevisionIfNeeded(in db: Database) throws -> Bool {
    let appliedRevision = try #sql(
      "SELECT revision FROM \"emailTreatmentClassifierState\" WHERE \"singletonID\" = 1",
      as: Int.self
    ).fetchOne(db) ?? 0
    guard appliedRevision < EmailTreatmentClassifier.revision else { return false }

    try reclassifyAll(in: db)
    try #sql(
      """
      INSERT INTO "emailTreatmentClassifierState" ("singletonID", "revision")
      VALUES (1, \(bind: EmailTreatmentClassifier.revision))
      ON CONFLICT ("singletonID") DO UPDATE SET "revision" = excluded."revision"
      """
    ).execute(db)
    return true
  }

  /// A synced correction may arrive without any local mail being ingested.
  /// Apply each distinct set once, in the same transaction as its fingerprint.
  @discardableResult
  public static func applyCorrectionsIfNeeded(in db: Database) throws -> Bool {
    let fingerprint = try correctionsFingerprint(in: db)
    guard try correctionsNeedApplying(in: db) else { return false }
    try reclassifyAll(in: db)
    try saveCorrectionsFingerprint(fingerprint, in: db)
    return true
  }

  static func applyCorrectionsIfNeeded(to database: any DatabaseWriter) async throws {
    guard try await database.read({ try correctionsNeedApplying(in: $0) }) else { return }
    try await database.write { _ = try applyCorrectionsIfNeeded(in: $0) }
  }

  static func correctionsNeedApplying(in db: Database) throws -> Bool {
    let previous = try String.fetchOne(db, sql:
      "SELECT correctionsFingerprint FROM emailTreatmentClassifierState WHERE singletonID = 1")
    return try previous != correctionsFingerprint(in: db)
  }

  private static func correctionsFingerprint(in db: Database) throws -> String {
    let overrides = try EmailSenderTreatmentOverride.all.fetchAll(db)
      .sorted { $0.senderKey < $1.senderKey }
    return ContentIdentity.sha256Hex(of: overrides.map {
      $0.senderKey + ":" + $0.treatment.rawValue
    }.joined(separator: "\u{001F}"))
  }

  private static func saveCorrectionsFingerprint(_ fingerprint: String, in db: Database) throws {
    try db.execute(sql: """
      INSERT INTO emailTreatmentClassifierState (singletonID, revision, correctionsFingerprint)
      VALUES (1, ?, ?) ON CONFLICT(singletonID) DO UPDATE
      SET correctionsFingerprint = excluded.correctionsFingerprint
      """, arguments: [EmailTreatmentClassifier.revision, fingerprint])
  }

  /// Stores a correction that wins over deterministic routing, then updates already-ingested mail
  /// from the same sender. Calling this method is the required explicit user action.
  @discardableResult
  public static func setSenderOverride(
    _ treatment: EmailTreatment, for sender: String, in db: Database
  ) throws -> [ContentPiece] {
    guard let senderKey = GmailHeaderParser.senderKey(from: sender) else { throw Failure.emptySender }
    try EmailSenderTreatmentOverride.upsert {
      EmailSenderTreatmentOverride.Draft(EmailSenderTreatmentOverride(senderKey: senderKey, treatment: treatment))
    }.execute(db)
    let pieces = try reclassifyAll(in: db)
    try saveCorrectionsFingerprint(correctionsFingerprint(in: db), in: db)
    return pieces
  }

  @discardableResult
  public static func removeSenderOverride(for sender: String, in db: Database) throws -> [ContentPiece] {
    guard let senderKey = GmailHeaderParser.senderKey(from: sender) else { throw Failure.emptySender }
    try EmailSenderTreatmentOverride.find(EmailSenderTreatmentOverride.id(for: senderKey)).delete().execute(db)
    let pieces = try reclassifyAll(in: db)
    try saveCorrectionsFingerprint(correctionsFingerprint(in: db), in: db)
    return pieces
  }
}
