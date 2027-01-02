import Foundation
import Observation

/// The Mark Ups under way in this launch. A run belongs to its article, not to the Reader that started it: it
/// goes on when Jon leaves, and a Reader opened later finds it here. A stored run that isn't here and hasn't
/// finished every part was cut short, by a failure or by the app closing.
@MainActor
@Observable
public final class MarkUpRuns {
  public static let shared = MarkUpRuns()

  public private(set) var running: Set<ContentPiece.ID> = []
  /// Moves when any article gains marks, so an open Reader reads them.
  public private(set) var revision = 0
  @ObservationIgnored private(set) var tasks: [ContentPiece.ID: Task<Void, Never>] = [:]

  public init() {}

  func start(_ id: ContentPiece.ID, _ work: @escaping @MainActor () async -> Void) {
    guard running.insert(id).inserted else { return }
    tasks[id] = Task {
      await work()
      running.remove(id)
      tasks[id] = nil
      revision += 1
    }
  }

  func saved() { revision += 1 }
}
