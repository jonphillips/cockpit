import Foundation

/// The tap owns the first read. A Reader for the same row joins it while it is pending.
@MainActor
public final class QuickLookTapLoader {
  public typealias Read = @Sendable (ContentPiece.ID) async throws -> QuickLookHTMLRequest?
  private let read: Read
  private var generation = UUID()
  public private(set) var pendingID: ContentPiece.ID?

  public init(read: @escaping Read = { try await QuickLookHTMLRequest.load(for: $0) }) {
    self.read = read
  }

  public func cancel() {
    generation = UUID()
    pendingID = nil
  }

  @discardableResult
  public func start(
    id: ContentPiece.ID,
    receive: @escaping @MainActor (QuickLookHTMLRequest?) -> Void
  ) -> Task<Void, Never> {
    generation = UUID()
    let token = generation
    pendingID = id
    return Task {
      let request = try? await read(id)
      guard generation == token else { return }
      pendingID = nil
      receive(request)
    }
  }
}
