import Foundation

/// Coordinates openings and records which readers actually appeared.
public struct TodayQuickLookReaderLifecycle: Sendable {
  public private(set) var displayID: ContentPiece.ID?
  public private(set) var openingID: ContentPiece.ID?
  private var opening = UUID()
  private var appeared: Set<ContentPiece.ID> = []

  public init() {}

  public mutating func open(_ id: ContentPiece.ID) -> UUID {
    opening = UUID()
    openingID = id
    displayID = nil
    return opening
  }

  public func isCurrent(_ token: UUID) -> Bool { opening == token }

  public mutating func show(_ id: ContentPiece.ID, token: UUID) {
    guard isCurrent(token), openingID == id else { return }
    displayID = id
    openingID = nil
  }

  public mutating func close() -> Bool {
    let wasOpening = openingID != nil
    opening = UUID()
    openingID = nil
    displayID = nil
    return wasOpening
  }

  public mutating func readerAppeared(_ id: ContentPiece.ID) { appeared.insert(id) }
  public mutating func takeLeave(_ id: ContentPiece.ID) -> Bool { appeared.remove(id) != nil }
  public mutating func clearOpened() { appeared.removeAll() }
}
