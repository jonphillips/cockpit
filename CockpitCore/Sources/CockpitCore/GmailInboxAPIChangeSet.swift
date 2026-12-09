import Foundation

extension GmailInboxAPI {
  /// Lists the delta without fetching bodies. The ingestor chooses a labels-only or full read per ID.
  func inboxChangeSet(
    accountID: String, since historyID: String, promotionsSince: Date
  ) async throws -> GmailInboxChangeSet {
    async let profile: GmailProfile = get(path: "profile")
    let history: (messageIDs: [String], pageCount: Int)
    do {
      history = try await listHistory(since: historyID)
    } catch let error as GmailInboxError where error.status == 404 {
      throw GmailInboxHistoryError.expiredCursor
    }
    let resolvedProfile = try await profile
    guard GmailInboxIngestor.canonicalAccountID(resolvedProfile.emailAddress)
      == GmailInboxIngestor.canonicalAccountID(accountID)
    else { throw GmailInboxError.accountChanged }

    let primaryInboxIDs = try await primaryInboxMessageIDs()
    let promotionsInboxIDs = try await promotionsInboxMessageIDs(since: promotionsSince)
    let membership = Self.changedInboxMembership(
      changedIDs: history.messageIDs, primaryInboxIDs: primaryInboxIDs,
      promotionsInboxIDs: promotionsInboxIDs)
    let changes = history.messageIDs.compactMap { id in
      membership[id].map { GmailInboxChange(id: id, category: $0) }
    }
    return GmailInboxChangeSet(
      accountID: resolvedProfile.emailAddress, historyID: resolvedProfile.historyID,
      pageCount: history.pageCount, changes: changes,
      departedMessageIDs: Self.departedChangedIDs(
        changedIDs: history.messageIDs, heldInboxIDs: Set(primaryInboxIDs).union(promotionsInboxIDs))
    )
  }
}
