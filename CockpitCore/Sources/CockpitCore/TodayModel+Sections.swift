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
