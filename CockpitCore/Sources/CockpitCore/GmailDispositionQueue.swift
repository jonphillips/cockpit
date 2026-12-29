import Dependencies
import Foundation
import Observation
import SQLiteData

/// Runs explicit Gmail dispositions optimistically while retaining the reversible service barrier.
@MainActor
@Observable
public final class GmailDispositionQueue {
  nonisolated private static let uncertainMessage = "Gmail didn't answer, so this may have gone through. Refresh to check."
  public static let maxConcurrentDispositions = 4
  public static let shared = GmailDispositionQueue()

  public struct Batch: Identifiable, Equatable, Sendable {
    public enum Phase: Equatable, Sendable { case running, undoing, settled }
    public enum Origin: Equatable, Sendable {
      case offerReview(ContentRole)
      case row
    }
    public struct Failure: Equatable, Sendable {
      public let contentPieceID: ContentPiece.ID
      public let message: String
      public init(contentPieceID: ContentPiece.ID, message: String) {
        self.contentPieceID = contentPieceID
        self.message = message
      }
    }

    public let id: UUID
    public let disposition: GmailSourceDisposition
    public let contentPieceIDs: [ContentPiece.ID]
    public let origin: Origin
    public var phase: Phase
    public var applied: [GmailDispositionLogEntry]
    public var appliedContentPieceIDs: [ContentPiece.ID]
    public var failures: [Failure]
    public var undoAttempted: Bool
    public var canUndo: Bool {
      phase != .settled || !applied.isEmpty || failures.contains { $0.message == GmailDispositionQueue.uncertainMessage }
    }
  }

  public struct Alert: Equatable, Identifiable, Sendable {
    public var id: String { title + message }
    public let title: String
    public let message: String
  }

  @ObservationIgnored @Dependency(\.defaultDatabase) private var database
  @ObservationIgnored @Dependency(\.gmailDispositionClient) private var client
  @ObservationIgnored @Dependency(\.backgroundTime) private var backgroundTime
  @ObservationIgnored @Dependency(\.date.now) private var now
  public internal(set) var batches: [Batch] = []
  public private(set) var hiddenContentPieceIDs: Set<ContentPiece.ID> = []
  public var alert: Alert?
  @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
  @ObservationIgnored private var reloadHandlers: [UUID: ReloadHandlerRegistration] = [:]
  @ObservationIgnored var batchReferences: [ObjectIdentifier: BatchReference] = [:]
  @ObservationIgnored private let callLimiter = GmailDispositionCallLimiter(limit: maxConcurrentDispositions)

  public init() {}

  public var liveBatches: [Batch] { batches.filter { $0.phase != .settled } }
  public var latestBatch: Batch? { batches.last }
  public var offerReviewBatches: [Batch] {
    batches.reversed().filter { if case .offerReview = $0.origin { true } else { false } }
  }

  /// Registers a projection owner that must reload before successful IDs can be unhidden.
  @discardableResult
  public func registerReloadHandler(
    owner: AnyObject, handlerID: UUID = UUID(), reload: @escaping @MainActor () async -> Void
  ) -> UUID {
    reloadHandlers[handlerID] = ReloadHandlerRegistration(owner: owner, reload: reload)
    return handlerID
  }

  public func unregisterReloadHandler(_ handlerID: UUID) {
    reloadHandlers[handlerID] = nil
  }

  public func setBatchReference(_ batchID: UUID?, owner: AnyObject) {
    let ownerID = ObjectIdentifier(owner)
    if let batchID {
      batchReferences[ownerID] = BatchReference(owner: owner, batchID: batchID)
    } else {
      batchReferences[ownerID] = nil
    }
    pruneSettledBatches()
  }

  @discardableResult
  public func submit(
    _ disposition: GmailSourceDisposition,
    contentPieceIDs: [ContentPiece.ID],
    origin: Batch.Origin = .row
  ) -> UUID? {
    guard disposition != .leave else { return nil }
    let liveIDs = Set(liveBatches.flatMap(\.contentPieceIDs))
    var seen: Set<ContentPiece.ID> = []
    let ids = contentPieceIDs.filter { seen.insert($0).inserted && !liveIDs.contains($0) }
    guard !ids.isEmpty else { return nil }
    let id = UUID()
    batches.append(Batch(
      id: id, disposition: disposition, contentPieceIDs: ids, origin: origin,
      phase: .running, applied: [], appliedContentPieceIDs: [], failures: [], undoAttempted: false))
    hiddenContentPieceIDs.formUnion(ids)
    tasks[id] = Task { [weak self] in
      guard let self else { return }
      await self.backgroundTime.run("Gmail disposition") { await self.run(id) }
    }
    return id
  }

  public func undo(_ batchID: UUID) async {
    guard let index = batches.firstIndex(where: { $0.id == batchID }) else { return }
    if batches[index].phase == .undoing {
      await tasks[batchID]?.value
      return
    }
    if batches[index].phase == .settled {
      batches[index].phase = .undoing
      hiddenContentPieceIDs.formUnion(batches[index].appliedContentPieceIDs)
      let task = Task { [weak self] in
        guard let self else { return }
        await self.backgroundTime.run("Undo Gmail disposition") { await self.restoreApplied(in: batchID) }
      }
      tasks[batchID] = task
      await task.value
      return
    }
    batches[index].phase = .undoing
    await tasks[batchID]?.value
  }

  public func dismiss(_ batchID: UUID) {
    guard let index = batches.firstIndex(where: { $0.id == batchID }), batches[index].phase == .settled
    else { return }
    batches.remove(at: index)
  }

  public func clearAlert() { alert = nil }

  public func waitForSettlement(_ batchID: UUID) async { await tasks[batchID]?.value }

}

private extension GmailDispositionQueue {
  func run(_ batchID: UUID) async {
    guard let initial = batch(batchID) else { return }
    let database = database
    let client = client.limited(by: callLimiter)
    let date = now
    let service = GmailDispositionService(client: client, now: { date })
    var next = 0
    await withTaskGroup(of: (ContentPiece.ID, Result<GmailDispositionLogEntry?, Error>).self) { group in
      func launch(_ id: ContentPiece.ID) {
        group.addTask {
          do { return (id, .success(try await service.apply(initial.disposition, toContentPieceID: id, in: database))) }
          catch { return (id, .failure(error)) }
        }
      }
      while next < initial.contentPieceIDs.count && next < Self.maxConcurrentDispositions {
        launch(initial.contentPieceIDs[next]); next += 1
      }
      while let (pieceID, result) = await group.next() {
        guard let index = batches.firstIndex(where: { $0.id == batchID }) else { continue }
        switch result {
        case let .success(entry):
          if let entry {
            batches[index].applied.append(entry)
            batches[index].appliedContentPieceIDs.append(pieceID)
          }
        case let .failure(error):
          if !(error is CancellationError) {
            batches[index].failures.append(.init(contentPieceID: pieceID, message: GmailRequestFailure.mayHaveReachedGmail(error) ? Self.uncertainMessage : error.localizedDescription))
          }
        }
        if batches[index].phase == .running && !Task.isCancelled && next < initial.contentPieceIDs.count {
          launch(initial.contentPieceIDs[next]); next += 1
        }
      }
    }
    guard let index = batches.firstIndex(where: { $0.id == batchID }) else { return }
    if Task.isCancelled {
      batches[index].phase = .settled
      await settle(batchID)
    } else if batches[index].phase == .undoing {
      await restoreApplied(in: batchID)
    } else {
      batches[index].phase = .settled
      await settle(batchID)
    }
  }

  func restoreApplied(in batchID: UUID) async {
    guard let index = batches.firstIndex(where: { $0.id == batchID }) else { return }
    batches[index].undoAttempted = true
    var entries = batches[index].applied
    var pieceIDsByEntry = Dictionary(uniqueKeysWithValues: zip(entries, batches[index].appliedContentPieceIDs).map { ($0.0.id, $0.1) })
    let uncertainIDs = batches[index].failures.filter { $0.message == Self.uncertainMessage }.map(\.contentPieceID)
    let recovered = await GmailDispositionRecovery.entries(
      for: uncertainIDs, operation: batches[index].disposition.loggedOperation, in: database)
    for (id, entry) in recovered where pieceIDsByEntry[entry.id] == nil {
      entries.append(entry)
      pieceIDsByEntry[entry.id] = id
    }
    let recoveredIDs = Set(recovered.map(\.0))
    let unresolved = batches[index].failures.filter {
      $0.message == Self.uncertainMessage && !recoveredIDs.contains($0.contentPieceID)
    }
    let client = client.limited(by: callLimiter)
    let date = now
    let service = GmailDispositionService(client: client, now: { date })
    let failed = await service.undo(entries, in: database)
    batches[index].applied = failed
    batches[index].appliedContentPieceIDs = failed.compactMap { pieceIDsByEntry[$0.id] }
    batches[index].failures = unresolved + failed.compactMap { entry in
      pieceIDsByEntry[entry.id].map {
        .init(contentPieceID: $0, message: "Gmail could not restore this message.")
      }
    }
    batches[index].phase = .settled
    await settle(batchID)
  }

  func settle(_ batchID: UUID) async {
    guard let index = batches.firstIndex(where: { $0.id == batchID }) else { return }
    let batch = batches[index]
    reloadHandlers = reloadHandlers.filter { $0.value.owner != nil }
    for registration in reloadHandlers.values { await registration.reload() }
    let successfulIDs = Set(batch.contentPieceIDs).subtracting(batch.failures.map(\.contentPieceID))
    hiddenContentPieceIDs.subtract(successfulIDs)
    hiddenContentPieceIDs.subtract(batch.failures.map(\.contentPieceID))
    tasks[batchID] = nil
    pruneSettledBatches()
    if !batch.failures.isEmpty {
      let action = batch.undoAttempted ? "restore" : batch.disposition == .trash ? "trash" : "archive"
      let count = batch.failures.count
      let uncertain = batch.failures.allSatisfy {
        $0.message == Self.uncertainMessage
      }
      alert = Alert(
        title: "Couldn't \(action) \(count) of \(batch.contentPieceIDs.count) emails",
        message: uncertain ? Self.uncertainMessage
          : batch.failures.first(where: { $0.message != Self.uncertainMessage })?.message ?? "Please try again.")
    }
  }

  func batch(_ id: UUID) -> Batch? { batches.first { $0.id == id } }


}
