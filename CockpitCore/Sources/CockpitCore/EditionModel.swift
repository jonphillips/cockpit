import Dependencies
import Foundation
import LLMClientKit
import Observation
import SQLiteData

/// The outcome of the current tail-compose attempt. It is deliberately separate from an Edition's
/// persisted state: a timeout can happen before an Edition opens.
public enum EditionCompositionState: Equatable, Sendable {
  case idle
  case composing(EditionCompositionPhase)
  case composed
  case empty
  case failed

  /// The action label used by every Today-surface affordance. Keeping it with the state makes a
  /// terminal failure read consistently whether it appears in the tail itself or the toolbar.
  public func controlTitle(hasEdition: Bool) -> String {
    if case .failed = self { return "Retry Tail" }
    return hasEdition ? "Recompose Tail" : "Compose Tail"
  }
}

public enum EditionCompositionPhase: Equatable, Sendable {
  case preparing
  case screeningCandidates
  case selectingEdition
  case saving

  public var title: String {
    switch self {
    case .preparing: "Preparing the tail"
    case .screeningCandidates: "Screening tail candidates"
    case .selectingEdition: "Selecting today’s tail"
    case .saving: "Saving today’s tail"
    }
  }

  public var detail: String {
    switch self {
    case .preparing: "Gathering new arrivals and unresolved carryovers."
    case .screeningCandidates: "Classifying material before editorial selection."
    case .selectingEdition: "Making the finite editorial selection. This can take a few minutes."
    case .saving: "Committing the completed tail."
    }
  }
}

private enum EditionCompositionTimeoutError: LocalizedError {
  case exceeded

  var errorDescription: String? {
    "Tail composition took longer than eight minutes. Nothing was published; try again."
  }
}

/// Resolves the caller exactly once while allowing the visible timeout to finish even when the
/// underlying model API ignores cooperative cancellation. All mutable state is actor-isolated.
private actor CompositionTimeoutRace<Value: Sendable> {
  typealias Outcome = Result<Value, Error>

  private var outcome: Outcome?
  private var continuation: CheckedContinuation<Value, Error>?
  private var operationTask: Task<Void, Never>?
  private var timeoutTask: Task<Void, Never>?

  func install(_ continuation: CheckedContinuation<Value, Error>) {
    if let outcome {
      continuation.resume(with: outcome)
    } else {
      self.continuation = continuation
    }
  }

  func setTasks(operation: Task<Void, Never>, timeout: Task<Void, Never>) {
    guard outcome == nil else {
      operation.cancel()
      timeout.cancel()
      return
    }
    operationTask = operation
    timeoutTask = timeout
  }

  func resolve(_ outcome: Outcome) {
    guard self.outcome == nil else { return }
    self.outcome = outcome

    let continuation = self.continuation
    self.continuation = nil
    let operationTask = self.operationTask
    self.operationTask = nil
    let timeoutTask = self.timeoutTask
    self.timeoutTask = nil

    // Cancelling is still valuable for cooperative clients. An uncooperative client may retain
    // its detached task until it returns, but it cannot hold this continuation or mutate UI state.
    operationTask?.cancel()
    timeoutTask?.cancel()
    continuation?.resume(with: outcome)
  }
}

private func runWithinTimeout<T: Sendable>(
  _ timeout: Duration,
  sleep: @escaping @Sendable (Duration) async throws -> Void,
  operation: @escaping @Sendable () async throws -> T
) async throws -> T {
  let race = CompositionTimeoutRace<T>()
  return try await withTaskCancellationHandler {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
      // These are intentionally detached from the caller: structured child tasks must finish
      // before their group returns, which would make an uncancellable model call a soft timeout.
      // The race owns their cancellation and resumes the UI-facing continuation at the deadline.
      let operationTask = Task.detached {
        do {
          await race.resolve(.success(try await operation()))
        } catch {
          await race.resolve(.failure(error))
        }
      }
      let timeoutTask = Task.detached {
        do {
          try await sleep(timeout)
          await race.resolve(.failure(EditionCompositionTimeoutError.exceeded))
        } catch is CancellationError {
          // Another terminal outcome won the race.
        } catch {
          await race.resolve(.failure(error))
        }
      }
      Task {
        await race.install(continuation)
        await race.setTasks(operation: operationTask, timeout: timeoutTask)
      }
    }
  } onCancel: {
    Task { await race.resolve(.failure(CancellationError())) }
  }
}

/// The `@Observable` model that owns the day's Edition (`AGENTS.md`: Edition behaviour is verified
/// through this, not the device). It triggers background composition and owns every
/// `EditionEntry` state transition, routing each through the validated state machine so an illegal
/// transition can never be persisted (IMPLEMENTATION-CONTRACT §3).
@MainActor
@Observable
public final class EditionModel {
  /// A known working device compose takes about six minutes (DECISIONS §23). Eight minutes keeps
  /// that path viable while ensuring the UI reaches a definite, retryable error instead of an
  /// indefinite spinner.
  public static let compositionTimeout: Duration = .seconds(8 * 60)

  @ObservationIgnored @Dependency(\.defaultDatabase) private var database
  @ObservationIgnored @Dependency(\.date.now) private var now
  @ObservationIgnored @Dependency(\.modelClient) private var modelClient
  @ObservationIgnored @CockpitFetch(CurrentEditionRequest()) public var current = .init()

  /// Surfaced while composition runs so the shell can show a composing state without blocking on
  /// it — composition can take minutes on device (DECISIONS §23).
  public private(set) var compositionState: EditionCompositionState = .idle
  public var errorMessage: String?
  private let timeout: Duration
  private let timeoutSleep: @Sendable (Duration) async throws -> Void
  private var attemptID: UUID?

  public init(timeout: Duration = EditionModel.compositionTimeout,
    timeoutSleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
    self.timeout = timeout; self.timeoutSleep = timeoutSleep
  }

  public var composesHere: Bool {
    (try? database.read { try ComposingDeviceOperations.canCompose(in: $0) }) ?? true
  }

  public var edition: Edition? { current.edition }
  public var entries: [CurrentEditionRequest.Row] { current.entries }
  /// The entry a piece has now. A recompose can drop or replace an entry while a Reader is still open
  /// on it, so a Reader looks its entry up here instead of keeping the ID it opened with. `nil` once the
  /// new tail leaves the piece out, and while yesterday's entry is `carried` and today's tail isn't saved
  /// yet: a carried entry takes no actions.
  public func entry(for contentPieceID: ContentPiece.ID) -> CurrentEditionRequest.Row? {
    entries.first { $0.contentPieceID == contentPieceID && $0.entryState != .carried }
  }
  public var isComposing: Bool {
    if case .composing = compositionState { return true }
    return false
  }

  /// Compose today's Edition if it does not already exist. The single judgment pass runs off the
  /// main actor inside the composer; `await` here releases the main actor while it works, so the
  /// UI stays responsive. Safe to call on every launch — it is a no-op once today is materialised.
  public func composeIfNeeded(
    targetSize: Int = EditionPolicy.defaultTargetSize, currentContext: String = ""
  ) async {
    await compose(targetSize: targetSize, currentContext: currentContext, force: false)
  }

  /// Explicit "reconsider": judge today's candidates again from scratch and replace today's entries
  /// once the new ones are ready (the Reader/Edition retry action). Unlike `composeIfNeeded` this is *not* a no-op when today already exists — it is
  /// the deliberate way to rebuild a stale, empty, or previously-failed Edition
  /// (IMPLEMENTATION-CONTRACT §3).
  public func recompose(
    targetSize: Int = EditionPolicy.defaultTargetSize, currentContext: String = ""
  ) async {
    await compose(targetSize: targetSize, currentContext: currentContext, force: true)
  }

  private func compose(targetSize: Int, currentContext: String, force: Bool) async {
    let attemptID = UUID()
    self.attemptID = attemptID
    compositionState = .composing(.preparing)
    errorMessage = nil
    let compositionNow = now
    let compositionDatabase = database
    let composer = EditionComposer(
      engine: JudgmentEngine(modelClient: modelClient),
      targetSize: targetSize, currentContext: currentContext,
      reportProgress: { [weak self] progress in
        await self?.report(progress, for: attemptID)
      })
    do {
      let result = try await runWithinTimeout(timeout, sleep: timeoutSleep) {
        if force {
          return try await composer.recompose(now: compositionNow, in: compositionDatabase)
        } else {
          return try await composer.composeIfNeeded(now: compositionNow, in: compositionDatabase)
        }
      }
      guard self.attemptID == attemptID else { return }
      switch result {
      case .composed, .alreadyComposed:
        compositionState = .composed
      case .doesNotCompose:
        compositionState = .idle
      case .nothingToCompose:
        compositionState = .empty
      }
      try await $current.load()
      guard self.attemptID == attemptID else { return }
      errorMessage = nil
      self.attemptID = nil
    } catch {
      guard self.attemptID == attemptID else { return }
      self.attemptID = nil
      compositionState = .failed
      errorMessage = error.localizedDescription
    }
  }

  private static func phase(for progress: EditionCompositionProgress) -> EditionCompositionPhase {
    switch progress {
    case .preparing: .preparing
    case .classifyingCandidates: .screeningCandidates
    case .selectingEdition: .selectingEdition
    case .saving: .saving
    }
  }

  private func report(_ progress: EditionCompositionProgress, for attemptID: UUID) {
    guard self.attemptID == attemptID else { return }
    compositionState = .composing(Self.phase(for: progress))
  }

  /// Opening a piece in the Reader (`admitted → seen`). The Reader that triggers it is S4; the
  /// transition lives here.
  public func markSeen(_ entryID: EditionEntry.ID) async {
    await run { try EditionOperations.markSeen(entryID, in: $0) }
  }

  /// Edition's resolution action (IMPLEMENTATION-CONTRACT §4): `admitted/seen → dismissed`.
  public func dismiss(_ entryID: EditionEntry.ID) async {
    await transition(entryID, to: .dismissed)
  }

  /// Save for Later (`admitted/seen → resolved`): resolves the Edition relationship and records
  /// the explicit deferred-attention membership in one atomic write (EDITION-EXPERIENCE §3).
  public func saveForLater(_ entryID: EditionEntry.ID) async {
    let date = now
    await run { try EditionOperations.saveForLater(entryID, at: date, in: $0) }
  }

  /// Add to Library (M2 S4): orthogonal to Edition state, per IMPLEMENTATION-CONTRACT §3–4 — it
  /// records the durable membership and never changes `entryState`.
  public func addToLibrary(_ entryID: EditionEntry.ID) async {
    let date = now
    await run { try EditionOperations.addToLibrary(entryID, at: date, in: $0) }
  }

  /// `isSubstantivePrimary` is inspectable and correctable from the Reader
  /// (IMPLEMENTATION-CONTRACT §1) — an explicit user correction, never model output.
  public func correctIsSubstantivePrimary(_ entryID: EditionEntry.ID, to value: Bool) async {
    await run { try EditionOperations.correctIsSubstantivePrimary(entryID, to: value, in: $0) }
  }

  /// The single validated transition entry point. Rejects every edge the state machine forbids
  /// (IMPLEMENTATION-CONTRACT §3); a rejection surfaces on `errorMessage` and changes nothing.
  public func transition(_ entryID: EditionEntry.ID, to newState: EditionEntryState) async {
    await run { try EditionOperations.transition(entryID, to: newState, in: $0) }
  }

  /// The shared write-then-reload-then-report shape every Reader action follows: run one
  /// deterministic operation in a transaction, refresh `current` from stored state, and surface a
  /// failure on `errorMessage` rather than throwing past the model.
  private func run(_ operation: @escaping @Sendable (Database) throws -> Void) async {
    do {
      try await database.write { db in try operation(db) }
      try await $current.load()
      errorMessage = nil
    } catch is CancellationError {
    } catch {
      errorMessage = error.localizedDescription
    }
  }
}
