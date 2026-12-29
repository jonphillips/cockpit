import Foundation

/// The tap owns the first read. A Reader for the same row joins it while it is pending.
@MainActor
public final class QuickLookTapLoader {
  public typealias Read = @Sendable (ContentPiece.ID) async throws -> QuickLookHTMLRequest?
  private let read: Read
  private var generation = UUID()
  private var joined: QuickLookHTMLRequest?
  public private(set) var pendingID: ContentPiece.ID?

  public init(read: @escaping Read = { try await QuickLookHTMLRequest.load(for: $0) }) {
    self.read = read
  }

  public func cancel() {
    generation = UUID()
    pendingID = nil
    joined = nil
  }

  /// Returns true while the tap's read for this row is out. That read then delivers the Reader's
  /// request, which is the newer of the two, even when the read itself fails.
  public func join(id: ContentPiece.ID, with request: QuickLookHTMLRequest) -> Bool {
    guard pendingID == id else { return false }
    joined = request
    return true
  }

  @discardableResult
  public func start(
    id: ContentPiece.ID,
    receive: @escaping @MainActor (QuickLookHTMLRequest?) -> Void
  ) -> Task<Void, Never> {
    generation = UUID()
    let token = generation
    pendingID = id
    joined = nil
    return Task {
      let request = try? await read(id)
      guard generation == token else { return }
      let delivered = joined ?? request
      pendingID = nil
      joined = nil
      receive(delivered)
    }
  }
}
