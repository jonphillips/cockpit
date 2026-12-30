import Dependencies
import Foundation
import SQLiteData

public struct GmailPolicyResult: Codable, Equatable, Sendable {
  public enum Stop: String, Codable, Sendable { case cancelled, notConfigured, authorization, unavailable }
  public var stop: Stop?
  public var trashed = 0
  public var alreadyGone = 0
  public var skipped = 0
  public var failed = 0
  public init() {}
}

/// Applies established disposition policies. It does not itself decide anything destructive: it Trashes
/// only messages an *enabled* policy matches, and it does so through the very same
/// `GmailDispositionService` a per-action Trash uses — so every policy disposition passes the barrier,
/// is logged, and is reversible (ADR-0002 D4/D6/D7). With no policy enabled it disposes nothing, which
/// is what keeps "AI classifies and proposes" from ever becoming "AI authorizes" (§8).
public struct GmailDispositionPolicyService: Sendable {
  private let disposition: GmailDispositionService

  public init(client: GmailDispositionClient, now: @escaping @Sendable () -> Date = Date.init) {
    self.disposition = GmailDispositionService(client: client, now: now)
  }

  /// Trashes every message an enabled policy matches (barrier-satisfied, once per message). Returns the
  /// log entries it created. A caller runs this after a sync/classification pass; it is idempotent, so
  /// re-running it does not re-Trash or duplicate log entries.
  @discardableResult
  public func applyEnabledPolicies(in database: any DatabaseWriter) async throws -> [GmailDispositionLogEntry] {
    try await runEnabledPolicies(in: database).entries
  }

  /// A failure for one message does not prevent other matching messages from being processed.
  public func runEnabledPolicies(
    in database: any DatabaseWriter
  ) async throws -> (entries: [GmailDispositionLogEntry], result: GmailPolicyResult) {
    let pieceIDs = try await database.read { db in
      try GmailDispositionPolicyOperations.matchingPieceIDs(in: db)
        .filter { try ComposingDeviceOperations.permitsPolicy(for: $0, in: db) }
    }
    var entries: [GmailDispositionLogEntry] = []
    var result = GmailPolicyResult()
    for id in pieceIDs {
      if Task.isCancelled { result.stop = .cancelled; break }
      do {
        guard try await database.read({ try ComposingDeviceOperations.permitsPolicy(for: id, in: $0) })
        else { result.skipped += 1; continue }
        if let entry = try await disposition.apply(.trash, toContentPieceID: id, in: database) {
          entries.append(entry)
          result.trashed += 1
        } else {
          result.skipped += 1
        }
      } catch GmailDispositionOperations.Failure.notGmailArtifact {
        result.skipped += 1
      } catch GmailDispositionOperations.Failure.resultNotCommitted {
        result.skipped += 1
      } catch let error as GmailDispositionError where error.status == 404 {
        result.alreadyGone += 1
      } catch let error as GmailDispositionError where error.status == 401 || error.reason == "authError" {
        result.stop = .authorization
        break
      } catch let error as GmailInboxError where error.status == 404 {
        result.alreadyGone += 1
      } catch is CancellationError {
        result.stop = .cancelled
        break
      } catch GmailDispositionConfigurationError.notConfigured {
        result.stop = .notConfigured
        break
      } catch where GmailInboxAuthorization.isRejected(error) {
        result.stop = .authorization
        break
      } catch {
        // URLSession reports a cancelled request as URLError, which isn't this message's failure.
        if Task.isCancelled { result.stop = .cancelled; break }
        result.failed += 1
      }
    }
    return (entries, result)
  }

  /// Applies an enabled policy to one specific piece after an explicit Reader action. It reuses
  /// policy matching (including the Find barrier and once-per-message guard) and then the existing
  /// disposition service (including its commit barrier and Undo log).
  @discardableResult
  public func applyEnabledPolicies(
    forContentPieceID id: ContentPiece.ID, in database: any DatabaseWriter
  ) async throws -> [GmailDispositionLogEntry] {
    let matches = try await database.read { db in
      try !ComposingDeviceOperations.isWaiting(in: db)
        && ComposingDeviceOperations.canCompose(in: db)
        && GmailDispositionPolicyOperations.matchingPieceIDs(in: db).contains(id)
    }
    guard matches, let entry = try await disposition.apply(.trash, toContentPieceID: id, in: database)
    else { return [] }
    return [entry]
  }
}
