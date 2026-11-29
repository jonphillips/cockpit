import CockpitCore
import Foundation

extension OfferWatchFilterPolling {
  static func record(
    _ message: GmailInboxMessage, muted: Set<String>, alertsEnabled: Bool,
    state: OfferWatchState, pairings: [OfferWatchPairing], now: Date, calendar: Calendar,
    dependencies: OfferWatchRuntimeDependencies
  ) async -> OfferWatchLedgerEntry {
    let sender = OfferWatchState.address(from: message.header(named: "From"))?.lowercased() ?? ""
    let subject = message.header(named: "Subject") ?? "(no subject)"
    let body = message.bodyPlainText.flatMap { HTMLText.normalizedText(from: $0) }
      ?? HTMLText.normalizedText(from: message.bodyHTML) ?? ""
    let imageOnly = body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    let isBulk = OfferWatchFilterGate.isBulk(message)
    let delay = message.internalDate.map { max(0, now.timeIntervalSince($0)) }
    if muted.contains(sender) {
      dependencies.log("Offer Watch filter muted sender: \(sender).")
      return .init(messageID: message.id, recordedAt: now, outcome: .muted, route: .filter,
        sender: sender, subject: subject, imageOnly: imageOnly)
    }
    let markerText = imageOnly ? "" : body
    guard isBulk, OfferWatchFilterGate.matches(subject: subject, text: markerText) else {
      return .init(messageID: message.id, recordedAt: now, outcome: .gateRejected, route: .filter,
        sender: sender, subject: subject, reason: "bulk or scarcity marker gate",
        verdictDelay: delay, imageOnly: imageOnly, bulkMail: isBulk)
    }
    let result = await dependencies.filterEvaluator.evaluate(subject: subject, text: imageOnly ? subject : body)
    switch result {
    case .modelUnavailable:
      dependencies.log("Offer Watch filter modelUnavailable.")
      await reportModelUnavailable(pairings: pairings, dependencies: dependencies)
      return .init(messageID: message.id, recordedAt: now, outcome: .modelUnavailable, route: .filter,
        sender: sender, subject: subject, reason: "on-device model unavailable", imageOnly: imageOnly)
    case let .failed(reason):
      return .init(messageID: message.id, recordedAt: now, outcome: .filterNo, route: .filter,
        sender: sender, subject: subject, reason: reason, imageOnly: imageOnly)
    case let .verdict(verdict):
      return await record(verdict, message: message, sender: sender, subject: subject, body: body,
        imageOnly: imageOnly, alertsEnabled: alertsEnabled, state: state,
        pairings: pairings, now: now, calendar: calendar, dependencies: dependencies)
    }
  }

  static func record(
    _ verdict: OfferWatchFilterVerdict, message: GmailInboxMessage, sender: String, subject: String,
    body: String, imageOnly: Bool, alertsEnabled: Bool, state: OfferWatchState,
    pairings: [OfferWatchPairing], now: Date, calendar: Calendar,
    dependencies: OfferWatchRuntimeDependencies
  ) async -> OfferWatchLedgerEntry {
    let evidenceSource = imageOnly ? subject : body
    guard OfferWatchFilterGate.evidence(verdict.evidence, appearsIn: evidenceSource) else {
      return .init(messageID: message.id, recordedAt: now, outcome: .rejectedEvidence, route: .filter,
        sender: sender, subject: subject, reason: "evidence not found verbatim", imageOnly: imageOnly)
    }
    let delay = message.internalDate.map { max(0, now.timeIntervalSince($0)) }
    guard verdict.isScarceOffer else {
      return .init(messageID: message.id, recordedAt: now, outcome: .filterNo, route: .filter,
        sender: sender, subject: subject, kind: verdict.kind, title: verdict.title,
        when: verdict.when, deadline: verdict.deadline, evidence: verdict.evidence,
        reason: "model said no", imageOnly: imageOnly)
    }
    let outcome: OfferWatchLedgerEntry.Outcome
    if alertsEnabled {
      let sentToday = state.ledger.filter {
        ($0.outcome == .sent || $0.outcome == .passive) && calendar.isDate($0.recordedAt, inSameDayAs: now)
      }.count
      let passive = sentToday >= OfferWatchState.dailyInterruptingCap
      let alert = OfferWatchPayload.status(
        title: sender.isEmpty ? "Offer" : sender, body: verdict.title,
        collapseID: "offer-watch-filter-\(message.id)")
      outcome = await deliver(alert, pairings: pairings, passive: passive, dependencies: dependencies)
        ? (passive ? .passive : .sent) : .undeliverable
    } else {
      outcome = .filterWouldAlert
    }
    return .init(messageID: message.id, recordedAt: now, outcome: outcome, route: .filter,
      sender: sender, subject: subject, kind: verdict.kind, title: verdict.title,
      when: verdict.when, deadline: verdict.deadline, evidence: verdict.evidence,
      verdictDelay: delay, imageOnly: imageOnly)
  }

  static func deliver(
    _ alert: OfferWatchAlert, pairings: [OfferWatchPairing], passive: Bool,
    dependencies: OfferWatchRuntimeDependencies
  ) async -> Bool {
    var accepted = false
    for pairing in pairings {
      guard let result = try? await dependencies.send(alert, pairing, passive) else { continue }
      APNsRefusalLogger.log(kind: "filter", pairing: pairing, delivery: result, log: dependencies.log)
      accepted = accepted || result.accepted
    }
    return accepted
  }

  static func reportModelUnavailable(
    pairings: [OfferWatchPairing], dependencies: OfferWatchRuntimeDependencies
  ) async {
    let report = OfferWatchPayload.status(
      title: "Offer Watch needs attention", body: "The on-device offer filter is unavailable.",
      collapseID: "offer-watch-status-model-unavailable")
    for pairing in pairings {
      guard let delivery = try? await dependencies.send(report, pairing, true) else { continue }
      APNsRefusalLogger.log(kind: "status", pairing: pairing, delivery: delivery, log: dependencies.log)
    }
  }
}
