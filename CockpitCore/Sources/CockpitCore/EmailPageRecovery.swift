import Foundation

/// Tracks repeated web-process termination for the current opening of an email.
public struct EmailPageRecovery: Equatable, Sendable {
  public enum Action: Equatable, Sendable {
    case reload
    case stop
  }

  private var id: ContentPiece.ID?
  private var activeTerminations = 0

  public init() {}

  public mutating func start(_ id: ContentPiece.ID) {
    self.id = id
    activeTerminations = 0
  }

  public mutating func terminated(_ id: ContentPiece.ID, appActive: Bool) -> Action {
    if self.id != id { start(id) }
    guard appActive else { return .reload }
    activeTerminations += 1
    return activeTerminations > 1 ? .stop : .reload
  }
}
