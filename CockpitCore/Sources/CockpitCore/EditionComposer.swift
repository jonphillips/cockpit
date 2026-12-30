import Foundation
import SQLiteData
import os

private let compositionLatencyLog = Logger(
  subsystem: "com.jonphillips.cockpit", category: "edition-composition")

/// Coarse, truthful milestones for a tail compose. The UI deliberately does not invent a
/// percentage: type batches finish out of order and selection is one finite-package call.
public enum EditionCompositionProgress: Sendable {
  case preparing
  case classifyingCandidates
  case selectingEdition
  case saving
}

/// Materialises the daily Edition (ADR-0001 D5). It drives the S2 `JudgmentEngine` **once** over
/// the day's candidates and writes the Edition, its entries, and the ContentPiece classifications
/// from the same pass. A plain `Sendable` value with `async` methods so the heavy judgment call
/// runs off the main actor — the shell never blocks on composition (which took 122s on a Mac in the
/// S2 run). Planning (`EditionPlanner`) and writing (`EditionEntryWriter`) are separate types; this
/// is the three-phase orchestration that keeps the model call outside any transaction.
public struct EditionComposer: Sendable {
  public enum Result: Equatable, Sendable {
    /// Today's Edition already exists; nothing was composed (materialise-once, ADR-0001 D5).
    case alreadyComposed(Edition.ID)
    /// A new Edition was composed and opened.
    case composed(Edition.ID)
    /// Sync is on and another device composes; nothing was read or written.
    case doesNotCompose
    /// No candidates for the day; no Edition row is created.
    case nothingToCompose
  }

  public enum CompositionError: LocalizedError, Equatable, Sendable {
    /// No candidate produced a valid judgment — a transport failure, or a response that decoded for
    /// none of them. The composition was rolled back (nothing committed) and can be retried; this is
    /// deliberately *not* a legitimate zero-entry Edition, which requires valid "declined" outcomes.
    case judgmentFailed(String)

    public var errorDescription: String? {
      switch self {
      case .judgmentFailed(let detail):
        "Composition failed — no candidate could be judged (\(detail)). Nothing was saved; try again."
      }
    }
  }

  private let engine: JudgmentEngine
  private let planner = EditionPlanner()
  private let writer = EditionEntryWriter()
  private let targetSize: Int
  private let currentContext: String
  private let reportProgress: @Sendable (EditionCompositionProgress) async -> Void

  public init(
    engine: JudgmentEngine = JudgmentEngine(),
    targetSize: Int = EditionPolicy.defaultTargetSize,
    currentContext: String = "",
    reportProgress: @escaping @Sendable (EditionCompositionProgress) async -> Void = { _ in }
  ) {
    self.engine = engine
    self.targetSize = targetSize
    self.currentContext = currentContext
    self.reportProgress = reportProgress
  }

  /// Compose today's Edition if it does not already exist. Three phases keep the model call outside
  /// any database transaction: close every earlier Edition and gather a plan,
  /// judge, then save today's Edition, already `open`, with its entries and cost in one write.
  @discardableResult
  public func composeIfNeeded(
    now: Date, in database: any DatabaseWriter
  ) async throws -> Result {
    try await compose(now: now, force: false, in: database)
  }

  private func compose(
    now: Date, force: Bool, in database: any DatabaseWriter
  ) async throws -> Result {
    guard try await database.read({ try ComposingDeviceOperations.canCompose(in: $0) }) else {
      return .doesNotCompose
    }
    let editionID = EditionDay.editionID(for: now)
    await reportProgress(.preparing)
    let preparation = try await database.write { db in
      try prepare(now: now, force: force, in: db)
    }
    let plan: EditionPlan
    let initialStates: [EditionEntry.ID: EditionEntryState]
    switch preparation {
    case .alreadyComposed: return .alreadyComposed(editionID)
    case .empty: return .nothingToCompose
    case let .ready(prepared, states): (plan, initialStates) = (prepared, states)
    }

    await reportProgress(.classifyingCandidates)
    let run = await engine.judge(
      candidates: plan.candidates, personalKnowledge: plan.personalKnowledge,
      currentContext: currentContext, targetSize: targetSize,
      onEditorialPassStart: { await reportProgress(.selectingEdition) })
    if Task.isCancelled {
      throw CancellationError()
    }
    Self.logCompositionLatency(run, candidates: plan.candidates.count, targetSize: targetSize)
    guard plan.candidates.isEmpty || run.outcomes.contains(where: { $0.errorDescription == nil }) else {
      throw CompositionError.judgmentFailed(run.outcomes.first?.errorDescription ?? "unknown error")
    }
    await reportProgress(.saving)
    if Task.isCancelled {
      throw CancellationError()
    }
    try await database.write { db in
      try Task.checkCancellation()
      guard try ComposingDeviceOperations.canCompose(in: db) else { throw CancellationError() }
      try save(run, plan: plan, initialStates: initialStates, force: force, editionID: editionID, now: now, in: db)
    }
    return .composed(editionID)
  }

}

extension EditionComposer {
  private func prepare(now: Date, force: Bool, in db: Database) throws -> CompositionPreparation {
    let editionID = EditionDay.editionID(for: now)
    let existing = try Edition.find(editionID).fetchOne(db)
    if let existing, existing.state != .composing, !force {
      return .alreadyComposed
    }
    let earlier = try Edition
      .where { $0.date.lt(EditionDay.start(of: now)) }
      .order { $0.date.desc() }
      .fetchAll(db)
    for previous in earlier where previous.state != .closed {
      try EditionOperations.finalize(previous, in: db)
    }
    let previous = earlier.first
    let plan = try self.planner.buildPlan(
      previousEditionID: previous?.id, since: previous?.date,
      ignoringEditionID: editionID, on: now, in: db)
    guard !plan.contexts.isEmpty else {
      if force, existing != nil {
        let entries = try EditionEntry.where { $0.editionID.eq(editionID) }.fetchAll(db)
        let unknown = try unjudgeablePieces(in: db)
        for entry in entries where !unknown.contains(entry.contentPieceID) {
          try EditionEntry.find(entry.id).delete().execute(db)
        }
      }
      return .empty
    }
    let entries = try EditionEntry.where { $0.editionID.eq(editionID) }.fetchAll(db)
    return .ready(plan, Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0.entryState) }))
  }

  private func save(
    _ run: JudgmentRun, plan: EditionPlan, initialStates: [EditionEntry.ID: EditionEntryState], force: Bool,
    editionID: Edition.ID, now: Date, in db: Database
  ) throws {
    let outcomesByID = Dictionary(uniqueKeysWithValues: run.outcomes.map { ($0.contentPieceID, $0) })
    // Preserve resolutions made while judgment was running. Earlier resolutions are
    // deliberately reconsidered by an explicit recompose.
    let current = try EditionEntry.where { $0.editionID.eq(editionID) }.fetchAll(db)
    let unknown = try unjudgeablePieces(in: db)
    var preservedPieces: Set<ContentPiece.ID> = []
    for entry in current {
      if unknown.contains(entry.contentPieceID)
        || (!force && entry.resolution != nil)
        || (initialStates[entry.id] != entry.entryState && [.dismissed, .resolved, .aged].contains(entry.entryState))
      {
        preservedPieces.insert(entry.contentPieceID)
      }
    }
    // A legacy ID goes before its derived replacement is written. If both exist, the duplicate trigger
    // copies the old dismissal onto the new entry, and a recompose couldn't bring the piece back.
    for entry in current where !preservedPieces.contains(entry.contentPieceID)
      && entry.id != EditionEntry.id(edition: editionID, piece: entry.contentPieceID)
    {
      try EditionEntry.find(entry.id).delete().execute(db)
    }
    try Edition.upsert {
      Edition.Draft(Edition(id: editionID, date: EditionDay.start(of: now), state: .open))
    }.execute(db)
    let kept = try self.writer.write(
      editionID: editionID, plan: plan, outcomesByID: outcomesByID, preserving: preservedPieces, in: db)
    for entry in current where !kept.contains(entry.id) && !preservedPieces.contains(entry.contentPieceID) {
      try EditionEntry.find(entry.id).delete().execute(db)
    }
    try Edition.find(editionID).update {
      $0.estimatedCostUSD = #bind(run.estimatedCost.map { NSDecimalNumber(decimal: $0).doubleValue })
      $0.promptVersion = #bind(JudgmentEngine.promptVersion)
      $0.modelName = #bind(run.modelName)
      $0.targetSize = #bind(self.targetSize)
      $0.composedAt = #bind(now)
      $0.state = #bind(EditionState.open)
    }.execute(db)
  }

  /// A synced piece can arrive before this device acquires its source.
  private func unjudgeablePieces(in db: Database) throws -> Set<ContentPiece.ID> {
    let artifacts = Set(try Artifact.select(\.contentPieceID).fetchAll(db).compactMap { $0 })
    let emails = Set(try ContentPiece.where { $0.kind.eq(ContentKind.email) }.select(\.id).fetchAll(db))
    let excluded = try CurationRouting.snapshot(in: db).editionExcludedContentPieceIDs
    return Set(try ContentPiece.select(\.id).fetchAll(db)).subtracting(artifacts).subtracting(emails).subtracting(excluded)
  }

  /// S6 measurement (DECISIONS §23): the per-pass latency split decides whether the residual budget
  /// gap is type- or editorial-dominated, which decides whether the deferred type-model swap is even
  /// the right lever. The token split tells the same story from the cost side — a large editorial
  /// input is the resent-body trim lever (S6 "out of scope"). Latencies, tokens, cost, and count
  /// carry no PII, so log them public. Read it in Console.app / the Xcode device console, filtered to
  /// subsystem `com.jonphillips.cockpit`, category `edition-composition`.
  private static func logCompositionLatency(
    _ run: JudgmentRun, candidates: Int, targetSize: Int
  ) {
    compositionLatencyLog.notice(
      """
      Composition latency: total=\(run.latency, format: .fixed(precision: 1))s \
      type=\(run.typePass.latency, format: .fixed(precision: 1))s \
      editorial=\(run.editorialPass.latency, format: .fixed(precision: 1))s \
      candidates=\(candidates) targetSize=\(targetSize) \
      typeTokens=\(run.typePass.usage?.inputTokens ?? -1)in/\(run.typePass.usage?.outputTokens ?? -1)out \
      editorialTokens=\(run.editorialPass.usage?.inputTokens ?? -1)in/\(run.editorialPass.usage?.outputTokens ?? -1)out \
      cost=\(run.estimatedCost.map { NSDecimalNumber(decimal: $0).stringValue } ?? "nil", privacy: .public) \
      model=\(run.modelName, privacy: .public)
      """)
  }

  /// Explicit recomposition (IMPLEMENTATION-CONTRACT §3: re-judgment on an explicit "reconsider").
  /// Judges from scratch, then updates today's entries in one write; until that write, and if it
  /// never comes, today's Edition stands. Distinct from `composeIfNeeded`, the once-daily materialiser that is a no-op once today
  /// exists: this is the deliberate retry path for an Edition the user wants rebuilt (an empty one, or
  /// one that predates a Personal Knowledge change). Carryover recomputes from the prior Edition
  /// exactly as if today had not yet composed.
  @discardableResult
  public func recompose(now: Date, in database: any DatabaseWriter) async throws -> Result {
    try await compose(now: now, force: true, in: database)
  }
}

private enum CompositionPreparation: Sendable {
  case alreadyComposed
  case empty
  case ready(EditionPlan, [EditionEntry.ID: EditionEntryState])
}
