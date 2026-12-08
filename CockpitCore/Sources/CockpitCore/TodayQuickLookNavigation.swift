import Foundation

/// Chooses the next row from the role section as Today showed it when quick look opened.
public enum TodayQuickLookNavigation {
  public enum Decision: Equatable, Sendable {
    case stay
    case advance(ContentPiece.ID)
    case close
  }

  public static func decision(
    for currentID: ContentPiece.ID,
    remainsInSection: Bool,
    originalSection: [ContentPiece.ID],
    stillVisible visibleIDs: Set<ContentPiece.ID>
  ) -> Decision {
    guard !remainsInSection else { return .stay }
    guard let nextID = nextID(after: currentID, in: originalSection, stillVisible: visibleIDs) else {
      return .close
    }
    return .advance(nextID)
  }

  public static func nextID(
    after currentID: ContentPiece.ID,
    in originalSection: [ContentPiece.ID],
    stillVisible visibleIDs: Set<ContentPiece.ID>
  ) -> ContentPiece.ID? {
    guard let index = originalSection.firstIndex(of: currentID) else { return nil }
    let nextIndex = index + 1
    if originalSection.indices.contains(nextIndex) {
      let nextID = originalSection[nextIndex]
      return visibleIDs.contains(nextID) ? nextID : nil
    }
    guard index > originalSection.startIndex else { return nil }
    let previousID = originalSection[index - 1]
    return visibleIDs.contains(previousID) ? previousID : nil
  }
}
