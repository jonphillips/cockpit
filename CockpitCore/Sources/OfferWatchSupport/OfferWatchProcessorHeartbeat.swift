import Foundation

extension OfferWatchProcessor {
  public func sendHeartbeat(
    state: inout OfferWatchState,
    pairings: [OfferWatchPairing],
    now: Date,
    calendar: Calendar,
    persist: @Sendable (OfferWatchState) async throws -> Void = { _ in }
  ) async throws {
    let alreadySentToday = state.lastHeartbeatAt.map { calendar.isDate($0, inSameDayAs: now) } ?? false
    guard calendar.component(.hour, from: now) >= 8, !alreadySentToday else { return }
    let since = now.addingTimeInterval(-24 * 60 * 60)
    let recent = state.ledger.filter { $0.recordedAt >= since }
    let screened = recent.count
    let alerts = recent.filter { $0.outcome == .sent || $0.outcome == .passive }.count
    let interrupted = recent.filter { $0.outcome == .interrupted }.count
    var timeFormat = Date.FormatStyle.dateTime.hour().minute()
    timeFormat.calendar = calendar
    let checkedAt = now.formatted(timeFormat)
    let interruptedText = interrupted > 0 ? ", \(interrupted) interrupted" : ""
    let alert = OfferWatchPayload.status(
      title: "Offer Watch",
      body: "Offer watch: checked \(checkedAt), \(screened) screened, \(alerts) alerts\(interruptedText).",
      collapseID: "offer-watch-heartbeat")
    let previous = state.lastHeartbeatAt
    state.lastHeartbeatAt = now
    do { try await persist(state) }
    catch {
      state.lastHeartbeatAt = previous
      throw error
    }
    var delivered = false
    for pairing in pairings {
      do {
        let result = try await send(alert, pairing, true)
        APNsRefusalLogger.log(kind: "heartbeat", pairing: pairing, delivery: result, log: log)
        if result.accepted { delivered = true }
      } catch {
        APNsRefusalLogger.log(kind: "heartbeat", pairing: pairing, delivery: nil, log: log)
      }
    }
    if !delivered {
      state.lastHeartbeatAt = previous
      try await persist(state)
    }
  }
}
