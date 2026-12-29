import Foundation

/// Selects the one row whose held HTML may be loaded without opening it.
public enum TodayQuickLookPreload {
  public static func target(_ candidate: ContentPiece.ID?, visiblePageFinished: Bool) -> ContentPiece.ID? {
    visiblePageFinished ? candidate : nil
  }

  /// False while an email is still opening, even if the page being replaced is the same email, so
  /// the end of every opening is a change that refills the spare.
  public static func visiblePageFinished(
    currentID: ContentPiece.ID?, displayID: ContentPiece.ID?, finishedPageID: ContentPiece.ID?
  ) -> Bool {
    guard let currentID else { return true }
    return displayID == currentID && finishedPageID == currentID
  }

  public static func candidate(
    todayVisible: Bool,
    appActive: Bool,
    reviewingOffer: Bool,
    currentID: ContentPiece.ID?,
    role: ContentRole?,
    originalSection: [ContentPiece.ID],
    sections: [TodayModel.RoleSection],
    rows: [TodayReadingQueueRequest.Row]
  ) -> ContentPiece.ID? {
    guard todayVisible, appActive, !reviewingOffer else { return nil }
    let candidate: ContentPiece.ID?
    if let currentID {
      guard let current = rows.first(where: { $0.id == currentID }),
        current.isGmailSource, current.editionEntryID == nil,
        let role, let section = sections.first(where: { $0.role == role }),
        section.rows.contains(where: { $0.id == currentID })
      else { return nil }
      candidate = TodayQuickLookNavigation.nextID(
        after: currentID, in: originalSection, stillVisible: Set(section.rows.map(\.id)))
    } else {
      candidate = sections.lazy.flatMap(\.displayedRows).first { row in
        rows.contains { $0.id == row.id && $0.isGmailSource && $0.editionEntryID == nil }
      }?.id
    }
    guard let candidate,
      let row = rows.first(where: { $0.id == candidate }),
      row.isGmailSource, row.editionEntryID == nil
    else { return nil }
    return candidate
  }

  public static func canTrade(
    loadedID: ContentPiece.ID?, loadedRequest: QuickLookHTMLRequest?,
    finished: Bool, id: ContentPiece.ID, request: QuickLookHTMLRequest
  ) -> Bool {
    finished && loadedID == id && loadedRequest == request
  }
}

/// Plans the spare's work. The caller performs each effect on its web view.
public struct TodayQuickLookPreloadLifecycle: Sendable {
  public enum Effect: Equatable, Sendable {
    case keep
    case clear
    case load(ContentPiece.ID)
  }

  private var candidateID: ContentPiece.ID?

  public init() {}

  public mutating func update(_ id: ContentPiece.ID?, visiblePageFinished: Bool) -> Effect {
    let target = TodayQuickLookPreload.target(id, visiblePageFinished: visiblePageFinished)
    guard target != candidateID else { return .keep }
    candidateID = target
    return target.map(Effect.load) ?? .clear
  }

  public func isCurrent(_ id: ContentPiece.ID) -> Bool { candidateID == id }

  public mutating func discard() { candidateID = nil }

  public mutating func trade(
    id: ContentPiece.ID, request: QuickLookHTMLRequest, loadedID: ContentPiece.ID?,
    loadedRequest: QuickLookHTMLRequest?, finished: Bool
  ) -> Bool {
    guard TodayQuickLookPreload.canTrade(
      loadedID: loadedID, loadedRequest: loadedRequest, finished: finished, id: id, request: request
    ) else { return false }
    candidateID = nil
    return true
  }

  public static func read(_ id: ContentPiece.ID) async throws -> QuickLookHTMLRequest? {
    try await QuickLookHTMLRequest.load(for: id)
  }
}
