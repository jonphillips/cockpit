import Foundation

/// Coordinates openings and records which readers actually appeared.
public struct TodayQuickLookReaderLifecycle: Sendable {
  public private(set) var displayID: ContentPiece.ID?
  public private(set) var openingID: ContentPiece.ID?
  public enum OpeningResult: Equatable, Sendable {
    case trade
    case loadVisible
    case obsolete
  }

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

  public mutating func completeOpening(
    _ id: ContentPiece.ID, token: UUID, request: QuickLookHTMLRequest?,
    loadedID: ContentPiece.ID?, loadedRequest: QuickLookHTMLRequest?, finished: Bool,
    preload: inout TodayQuickLookPreloadLifecycle
  ) -> OpeningResult {
    guard isCurrent(token), openingID == id else { return .obsolete }
    let traded = request.map {
      preload.trade(id: id, request: $0, loadedID: loadedID, loadedRequest: loadedRequest, finished: finished)
    } ?? false
    if !traded { preload.discard() }
    show(id, token: token)
    return traded ? .trade : .loadVisible
  }

  public func canUpdatePreload() -> Bool { openingID == nil }

  public mutating func close(preload: inout TodayQuickLookPreloadLifecycle) -> Bool {
    let wasOpening = openingID != nil
    if wasOpening { preload.discard() }
    opening = UUID()
    openingID = nil
    displayID = nil
    return wasOpening
  }

  public mutating func readerAppeared(_ id: ContentPiece.ID) { appeared.insert(id) }
  public mutating func takeLeave(_ id: ContentPiece.ID) -> Bool { appeared.remove(id) != nil }
  public mutating func clearOpened() { appeared.removeAll() }
}
