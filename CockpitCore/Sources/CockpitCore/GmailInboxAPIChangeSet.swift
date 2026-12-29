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
    return Self.changeSet(
      accountID: resolvedProfile.emailAddress, historyID: resolvedProfile.historyID,
      pageCount: history.pageCount, changedIDs: history.messageIDs, primary: primary, promotions: promotions)
  }

  static func listing(_ page: GmailMessageList) -> (ids: Set<String>, truncated: Bool) {
    (Set(page.messages?.map(\.id) ?? []), page.nextPageToken != nil)
  }

  static func changeSet(
    accountID: String, historyID: String?, pageCount: Int, changedIDs: [String],
    primary: (ids: Set<String>, truncated: Bool), promotions: (ids: Set<String>, truncated: Bool)
  ) -> GmailInboxChangeSet {
    let membership = changedInboxMembership(
      changedIDs: changedIDs, primaryInboxIDs: primary.ids, promotionsInboxIDs: promotions.ids)
    let changes = changedIDs.compactMap { id in
      membership[id].map { GmailInboxChange(id: id, category: $0) }
    }
    let missing = departedChangedIDs(changedIDs: changedIDs, heldInboxIDs: primary.ids.union(promotions.ids))
    let truncated = primary.truncated || promotions.truncated
    return GmailInboxChangeSet(
      accountID: accountID, historyID: historyID, pageCount: pageCount, changes: changes,
      departedMessageIDs: truncated ? [] : missing, unlistedMessageIDs: truncated ? missing : [])
  }
}
