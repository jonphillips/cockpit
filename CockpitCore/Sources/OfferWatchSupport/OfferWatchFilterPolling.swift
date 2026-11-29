import CockpitCore
import Foundation

enum OfferWatchFilterPolling {
  static func poll(
    state: inout OfferWatchState, pairings: [OfferWatchPairing], accountID: String,
    token: String, now: Date, calendar: Calendar, dependencies: OfferWatchRuntimeDependencies
  ) async throws {
    let client = dependencies.inboxClient(token)
    guard let cursor = state.historyID, let promotionsSince = state.promotionsSince else {
      let baseline = try await client.currentInbox()
      state.historyID = baseline.historyID
      state.promotionsSince = now
      return
    }
    let snapshot: GmailInboxSnapshot
    do {
      snapshot = try await client.inboxChanges(accountID, cursor, promotionsSince)
    } catch GmailInboxHistoryError.expiredCursor {
      let baseline = try await client.currentInbox()
      state.historyID = baseline.historyID
      state.promotionsSince = now
      state.cursorGaps = (state.cursorGaps ?? []) + [now]
      dependencies.log("Offer Watch filter history cursor expired; baseline reset and gap logged.")
      return
    }
    let muted = try dependencies.mutedAddresses()
    let filterAlertsEnabled = try dependencies.filterAlertsEnabled()
    let known = Set(state.ledger.map(\.messageID))
    for message in snapshot.messages where !known.contains(message.id) {
      let entry = await record(
        message, muted: muted, alertsEnabled: filterAlertsEnabled, state: state,
        pairings: pairings, now: now, calendar: calendar, dependencies: dependencies)
      state.ledger.append(entry)
    }
    if snapshot.failures.isEmpty {
      state.historyID = snapshot.historyID
    } else {
      for failure in snapshot.failures {
        dependencies.log("Offer Watch filter held cursor for failed message \(failure.messageID): \(failure.description)")
      }
    }
  }

}
