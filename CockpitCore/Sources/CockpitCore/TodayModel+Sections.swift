import Foundation
import Observation

extension TodayModel {
  struct SectionsCache {
    let identity = UUID()
    let rows: [TodayRequest.Row]
    let order: ContentRole.RowOrder
    let hidden: Set<ContentPiece.ID>
    let expanded: Set<ContentRole>
    let result: [RoleSection]
  }

  /// The orientation sections are content roles, in the same order used by the reading queue.
  public var sections: [RoleSection] {
    let rows = content.rows
    let order = opinionRowOrder
    let hidden = dispositionQueue.hiddenContentPieceIDs
    let expanded = expandedRoles
    if let cache = sectionsCache, cache.rows == rows, cache.order == order,
      cache.hidden == hidden, cache.expanded == expanded { return cache.result }
    let grouped = Dictionary(grouping: rows.filter {
      !OfferPieces.isOffer(role: $0.role, treatment: $0.treatment) && !hidden.contains($0.id)
    }, by: \.role)
    let result = ContentRole.allCases.sorted { $0.sortOrder < $1.sortOrder }.compactMap { role -> RoleSection? in
      guard let group = grouped[role], !group.isEmpty else { return nil }
      return RoleSection(
        role: role, rows: Self.ordered(group, role: role, opinionChoice: order),
        isExpanded: expanded.contains(role))
    }
    sectionsCache = SectionsCache(rows: rows, order: order, hidden: hidden, expanded: expanded, result: result)
    return result
  }

  public func rows(for role: ContentRole) -> [TodayRequest.Row] {
    let matching = content.rows.filter {
      $0.role == role && !OfferPieces.isOffer(role: $0.role, treatment: $0.treatment)
    }
    return Self.ordered(matching, role: role, opinionChoice: opinionRowOrder)
  }

  /// Computes each row's newsletter name once per sort.
  private static func ordered(
    _ rows: [TodayRequest.Row], role: ContentRole, opinionChoice: ContentRole.RowOrder
  ) -> [TodayRequest.Row] {
    rows.map { (row: $0, name: $0.sender) }.sorted {
      ContentRoleRowOrdering.precedes(
        order: role.rowOrder(opinionChoice: opinionChoice),
        newsletterName: $0.name, arrivedAt: $0.row.arrivedAt, id: $0.row.id,
        newsletterName: $1.name, arrivedAt: $1.row.arrivedAt, id: $1.row.id)
    }.map(\.row)
  }
}
