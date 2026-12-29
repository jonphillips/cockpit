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

  public var sections: [RoleSection] {
    let rows = content.rows
    let order = opinionRowOrder
    let hidden = dispositionQueue.hiddenContentPieceIDs
    let expanded = expandedRoles
    if let cache = sectionsCache, cache.rows == rows, cache.order == order,
      cache.hidden == hidden, cache.expanded == expanded { return cache.result }
    let grouped = Dictionary(grouping: rows.filter {
      !OfferPieces.isOffer(role: $0.role, treatment: $0.treatment) && !hidden.contains($0.id)
    }.map { (row: $0, name: $0.sender) }, by: { $0.row.role })
    let result = ContentRole.allCases.sorted { $0.sortOrder < $1.sortOrder }.compactMap { role -> RoleSection? in
      guard let group = grouped[role], !group.isEmpty else { return nil }
      let sorted = group.sorted {
        ContentRoleRowOrdering.precedes(
          order: role.rowOrder(opinionChoice: order),
          newsletterName: $0.name, arrivedAt: $0.row.arrivedAt, id: $0.row.id,
          newsletterName: $1.name, arrivedAt: $1.row.arrivedAt, id: $1.row.id)
      }.map(\.row)
      return RoleSection(role: role, rows: sorted, isExpanded: expanded.contains(role))
    }
    sectionsCache = SectionsCache(rows: rows, order: order, hidden: hidden, expanded: expanded, result: result)
    return result
  }

}

extension TodayModel {
  public func rows(for role: ContentRole) -> [TodayRequest.Row] {
    content.rows.filter {
      $0.role == role && !OfferPieces.isOffer(role: $0.role, treatment: $0.treatment)
    }.sorted {
      ContentRoleRowOrdering.precedes(
        order: role.rowOrder(opinionChoice: opinionRowOrder),
        newsletterName: $0.sender,
        arrivedAt: $0.arrivedAt,
        id: $0.id,
        newsletterName: $1.sender,
        arrivedAt: $1.arrivedAt,
        id: $1.id
      )
    }
  }
}
