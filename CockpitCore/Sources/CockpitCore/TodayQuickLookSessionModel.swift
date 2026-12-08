import Foundation
import Observation

/// Owns Today quick look navigation and its reader-leave boundary for one presentation.
@MainActor
@Observable
public final class TodayQuickLookSessionModel: Identifiable {
  public enum Reconciliation: Equatable, Sendable {
    case stay
    case waitingForRow(ContentPiece.ID)
    case advance(leaving: ContentPiece.ID?, to: ContentPiece.ID)
    case close(leaving: ContentPiece.ID?)
  }

  public let id: UUID
  public let role: ContentRole
  public let openingRowID: ContentPiece.ID
  public private(set) var sectionRowIDs: [ContentPiece.ID]
  public private(set) var currentRow: TodayReadingQueueRequest.Row

  @ObservationIgnored private var leftRowIDs: Set<ContentPiece.ID> = []
  @ObservationIgnored private var isClosed = false

  public init(
    row: TodayReadingQueueRequest.Row,
    role: ContentRole,
    sectionRowIDs: [ContentPiece.ID],
    id: UUID = UUID()
  ) {
    self.id = id
    self.role = role
    openingRowID = row.id
    self.sectionRowIDs = sectionRowIDs
    currentRow = row
  }

  public func reconcile(
    sections: [TodayModel.RoleSection],
    queueRows: [TodayReadingQueueRequest.Row],
    currentRowDispositionPending: Bool = false,
    pendingSectionRowIDs: [ContentPiece.ID]? = nil
  ) -> Reconciliation {
    guard !isClosed, currentRow.editionEntryID == nil else { return .stay }
    let currentID = currentRow.id
    if currentRowDispositionPending {
      if let pendingSectionRowIDs, pendingSectionRowIDs.contains(currentID) {
        sectionRowIDs = pendingSectionRowIDs
      }
      return .stay
    }
    let visibleSectionIDs = sections.first(where: { $0.role == role })?.rows.map(\.id) ?? []
    guard !visibleSectionIDs.contains(currentID) else {
      sectionRowIDs = visibleSectionIDs
      return .stay
    }

    let decision = TodayQuickLookNavigation.decision(
      for: currentID,
      remainsInSection: false,
      originalSection: sectionRowIDs,
      stillVisible: Set(visibleSectionIDs)
    )
    switch decision {
    case .stay:
      return .stay
    case .close:
      isClosed = true
      return .close(leaving: markLeft(currentID))
    case let .advance(nextID):
      guard let nextRow = queueRows.first(where: { $0.id == nextID }) else {
        return .waitingForRow(nextID)
      }
      let leavingID = markLeft(currentID)
      currentRow = nextRow
      sectionRowIDs = visibleSectionIDs
      return .advance(leaving: leavingID, to: nextID)
    }
  }

  /// Ends the session and returns the current row's leave event once. Process transfer suppresses it.
  @discardableResult
  public func close(suppressingLeave: Bool = false) -> ContentPiece.ID? {
    guard !isClosed else { return nil }
    isClosed = true
    let leavingID = markLeft(currentRow.id)
    return suppressingLeave ? nil : leavingID
  }

  private func markLeft(_ id: ContentPiece.ID) -> ContentPiece.ID? {
    leftRowIDs.insert(id).inserted ? id : nil
  }
}
