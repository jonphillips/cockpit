import Foundation
import SQLiteData

public enum TodayAttentionReason: String, Codable, QueryBindable, Sendable {
  case cleared, departed, returned
}

/// A local record of explicit attention and Gmail Inbox transitions.
@Table("todayAttentions")
public struct TodayAttention: Equatable, Identifiable, Sendable {
  @Column(primaryKey: true) public let contentPieceID: ContentPiece.ID
  public let clearedAt: Date
  public let reason: TodayAttentionReason

  public var id: ContentPiece.ID { contentPieceID }

  public init(contentPieceID: ContentPiece.ID, clearedAt: Date, reason: TodayAttentionReason = .cleared) {
    self.contentPieceID = contentPieceID
    self.clearedAt = clearedAt
    self.reason = reason
  }
}

@Selection
struct DepartedGmailArtifactLookup: Equatable, Sendable {
  let contentPieceID: ContentPiece.ID?
}

/// Deterministic, Cockpit-local Today resolution. The API intentionally has no provider client:
/// provider mutation begins only after Gate 3 and an explicit authorized disposition policy.
public enum TodayAttentionOperations {
  public enum Failure: Error, Equatable, Sendable {
    case notGmailContentPiece
  }

  public static func clear(_ id: ContentPiece.ID, at date: Date, in db: Database) throws {
    guard try ContentPiece.find(id).fetchOne(db)?.kind == .email,
      try Artifact.where({
        $0.contentPieceID.eq(id) && $0.transport.eq(StreamTransport.gmail)
      }).fetchOne(db) != nil
    else { throw Failure.notGmailContentPiece }

    try TodayAttention.insert {
      TodayAttention.Draft(contentPieceID: id, clearedAt: date, reason: .cleared)
    } onConflictDoUpdate: { row in
      row.reason = #bind(TodayAttentionReason.cleared)
      row.clearedAt = #bind(date)
    }.execute(db)
  }

  public static func markReturned(providerID: String, at date: Date, in db: Database) throws {
    guard let artifact = try Artifact.where({
      $0.transport.eq(StreamTransport.gmail) && $0.providerID.eq(providerID)
    }).fetchOne(db), let pieceID = artifact.contentPieceID,
      try TodayAttention.find(pieceID).fetchOne(db)?.reason != .cleared
    else { return }
    let active = try GmailDispositionLogEntry.where {
      $0.providerID.eq(providerID) && $0.reversedAt.is(nil)
    }.fetchAll(db)
    let reason = try TodayAttention.find(pieceID).fetchOne(db)?.reason
    guard active.allSatisfy({ $0.appliedAt <= date }),
      reason == .departed || !active.isEmpty else { return }
    for entry in active {
      try GmailDispositionOperations.markReversed(entryID: entry.id, at: date, in: db)
    }
    if reason == nil {
      try TodayAttention.insert {
        TodayAttention.Draft(contentPieceID: pieceID, clearedAt: date, reason: .returned)
      }.execute(db)
      return
    }
    try TodayAttention.find(pieceID).update {
      $0.reason = #bind(TodayAttentionReason.returned)
      $0.clearedAt = #bind(date)
    }.execute(db)
  }

  /// Clears every Today concern whose Gmail message has left the Primary Inbox *externally* — archived
  /// or trashed directly in Gmail, not through Cockpit. This is the write half of the delta-sync
  /// reconciliation (see `GmailInboxAPI.departedChangedIDs`), so the surface reflects the provider
  /// instead of growing without bound. Provider ids that were never ingested, or are not Gmail-backed,
  /// are skipped. Idempotent, and never mutates Gmail. It records `departed`, so `markReturned` can bring
  /// the row back; Jon's own `cleared` is left as it is.
  ///
  /// A departure Cockpit *itself* caused (an Archive/Trash still un-reversed in the disposition log) is
  /// deliberately skipped: that row is already hidden from Today by `TodayRequest` and, crucially, is
  /// still reversible. Marking it `departed` too would shadow that: after an Undo clears the log entry,
  /// the row would stay off Today until a later sync saw the message back (ADR-0002 D9). Reconciliation is the
  /// strict complement of Cockpit-initiated disposition, not an overlap.
  /// Returns how many rows it cleared; a Cockpit disposition that can still be undone is skipped (D9).
  @discardableResult
  public static func clearDeparted(providerIDs: [String], at date: Date, in db: Database) throws -> Int {
    var cleared = 0
    let cockpitDisposedProviderIDs = Set(
      try GmailDispositionLogEntry.where { $0.reversedAt.is(nil) }.fetchAll(db).map(\.providerID))
    for providerID in Set(providerIDs) {
      if let attempt = try GmailDispositionAttempt.find(providerID).fetchOne(db) {
        _ = try attempt.record(in: db)
        try GmailDispositionAttempt.find(providerID).delete().execute(db)
        cleared += 1
        continue
      }
      guard !cockpitDisposedProviderIDs.contains(providerID) else { continue }
      guard let artifact = try (Artifact.where({
        $0.transport.eq(StreamTransport.gmail) && $0.providerID.eq(providerID)
      }).select { DepartedGmailArtifactLookup.Columns(contentPieceID: $0.contentPieceID) }
        .fetchOne(db)), let contentPieceID = artifact.contentPieceID else { continue }
      if let existing = try TodayAttention.find(contentPieceID).fetchOne(db) {
        guard existing.reason == .returned else { continue }
        try TodayAttention.find(contentPieceID).update {
          $0.reason = #bind(TodayAttentionReason.departed)
          $0.clearedAt = #bind(date)
        }.execute(db)
      } else {
        try TodayAttention.insert {
          TodayAttention.Draft(TodayAttention(
            contentPieceID: contentPieceID, clearedAt: date, reason: .departed))
        }.execute(db)
      }
      cleared += 1
    }
    return cleared
  }
}
