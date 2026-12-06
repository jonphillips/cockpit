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
    var holdCursor = !snapshot.failures.isEmpty
    var modelUnavailable = false
    for message in snapshot.messages where !known.contains(message.id) {
      // A watched sender's mail belongs to the Watched route, whose search may not have indexed it yet.
      // Recording it here would make that route skip it.
      if isWatched(message, state: state) { continue }
      let entry: OfferWatchLedgerEntry?
      do {
        entry = try await record(
          message, muted: muted, alertsEnabled: filterAlertsEnabled, state: state,
          pairings: pairings, now: now, calendar: calendar, dependencies: dependencies)
      } catch let error as FilterSendFailure {
        if let recorded = error.recorded { state.ledger.append(recorded) }
        throw error.underlying
      }
      guard let entry else {
        // APNs refused the watcher's credentials (S-w1b): read this batch again next poll.
        holdCursor = true
        continue
      }
      if entry.outcome == .modelUnavailable { modelUnavailable = true }
      state.ledger.append(entry)
    }
    if modelUnavailable {
      try await reportModelUnavailable(
        state: &state, pairings: pairings, now: now, calendar: calendar, dependencies: dependencies)
    }
    for failure in snapshot.failures {
      dependencies.log("Offer Watch filter held cursor for failed message \(failure.messageID): \(failure.description)")
    }
    if !holdCursor { state.historyID = snapshot.historyID }
  }

  static func isWatched(_ message: GmailInboxMessage, state: OfferWatchState) -> Bool {
    guard let sender = OfferWatchState.address(from: message.header(named: "From"))?.lowercased() else { return false }
    return state.senders[sender] != nil
  }

}
