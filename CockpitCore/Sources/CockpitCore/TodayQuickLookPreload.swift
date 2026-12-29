import Foundation

/// Selects the one row whose held HTML may be loaded without opening it.
public enum TodayQuickLookPreload {
  public static func target(_ candidate: ContentPiece.ID?, visiblePageFinished: Bool) -> ContentPiece.ID? {
    visiblePageFinished ? candidate : nil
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
