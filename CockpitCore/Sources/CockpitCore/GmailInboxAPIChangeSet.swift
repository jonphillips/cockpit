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

    let primary = try await primaryInboxListing()
    let promotions = try await promotionsInboxListing(since: promotionsSince)
    let primaryInboxIDs = primary.ids
    let promotionsInboxIDs = promotions.ids
    let membership = Self.changedInboxMembership(
      changedIDs: history.messageIDs, primaryInboxIDs: primaryInboxIDs,
      promotionsInboxIDs: promotionsInboxIDs)
    let changes = history.messageIDs.compactMap { id in
      membership[id].map { GmailInboxChange(id: id, category: $0) }
    }
    let missing = Self.departedChangedIDs(
      changedIDs: history.messageIDs, heldInboxIDs: primary.ids.union(promotions.ids))
    let truncated = primary.truncated || promotions.truncated

    return GmailInboxChangeSet(
      accountID: resolvedProfile.emailAddress, historyID: resolvedProfile.historyID,
      pageCount: history.pageCount, changes: changes,
      departedMessageIDs: truncated ? [] : missing,
      unlistedMessageIDs: truncated ? missing : []
    )
  }
}
