import CockpitCore
import Foundation

extension OfferWatchFilterPolling {
  static func record(
    _ message: GmailInboxMessage, muted: Set<String>, alertsEnabled: Bool,
    state: OfferWatchState, pairings: [OfferWatchPairing], now: Date, calendar: Calendar,
    dependencies: OfferWatchRuntimeDependencies
  ) async throws -> OfferWatchLedgerEntry? {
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
      return .init(messageID: message.id, recordedAt: now, outcome: .modelUnavailable, route: .filter,
        sender: sender, subject: subject, reason: "on-device model unavailable", imageOnly: imageOnly)
    case let .failed(reason):
      return .init(messageID: message.id, recordedAt: now, outcome: .filterNo, route: .filter,
        sender: sender, subject: subject, reason: reason, imageOnly: imageOnly)
    case let .verdict(verdict):
      return try await record(verdict, message: message, sender: sender, subject: subject, body: body,
        imageOnly: imageOnly, alertsEnabled: alertsEnabled, state: state,
        pairings: pairings, now: now, calendar: calendar, dependencies: dependencies)
    }
  }

  static func record(
    _ verdict: OfferWatchFilterVerdict, message: GmailInboxMessage, sender: String, subject: String,
    body: String, imageOnly: Bool, alertsEnabled: Bool, state: OfferWatchState,
    pairings: [OfferWatchPairing], now: Date, calendar: Calendar,
    dependencies: OfferWatchRuntimeDependencies
  ) async throws -> OfferWatchLedgerEntry? {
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
    if alertsEnabled {
      return try await deliverAlert(
        verdict, message: message, sender: sender, subject: subject, imageOnly: imageOnly,
        delay: delay, state: state, pairings: pairings, now: now, calendar: calendar,
        dependencies: dependencies)
    }
    return .init(messageID: message.id, recordedAt: now, outcome: .filterWouldAlert, route: .filter,
      sender: sender, subject: subject, kind: verdict.kind, title: verdict.title,
      when: verdict.when, deadline: verdict.deadline, evidence: verdict.evidence,
      verdictDelay: delay, imageOnly: imageOnly)
  }

  private static func deliverAlert(
    _ verdict: OfferWatchFilterVerdict, message: GmailInboxMessage, sender: String, subject: String,
    imageOnly: Bool, delay: TimeInterval?, state: OfferWatchState, pairings: [OfferWatchPairing],
    now: Date, calendar: Calendar, dependencies: OfferWatchRuntimeDependencies
  ) async throws -> OfferWatchLedgerEntry? {
    let sentToday = state.ledger.filter {
      ($0.outcome == .sent || $0.outcome == .passive || $0.outcome == .interrupted)
        && calendar.isDate($0.recordedAt, inSameDayAs: now)
    }.count
    let passive = sentToday >= OfferWatchState.dailyInterruptingCap
    let alert = OfferWatchPayload.alert(
      from: message.header(named: "From"), subject: verdict.title.isEmpty ? subject : verdict.title,
      messageID: message.id)
    let pending = OfferWatchLedgerEntry(
      messageID: message.id, recordedAt: now, outcome: .sending, route: .filter,
      sender: sender, subject: subject, kind: verdict.kind, title: verdict.title,
      when: verdict.when, deadline: verdict.deadline, evidence: verdict.evidence,
      verdictDelay: delay, imageOnly: imageOnly)
    var pendingState = state
    pendingState.ledger.append(pending)
    try await dependencies.saveState(pendingState)
    let delivery: FilterDelivery
    do {
      delivery = try await deliver(alert, pairings: pairings, passive: passive, dependencies: dependencies)
    } catch let error as FilterSendFailure {
      var recorded: OfferWatchLedgerEntry?
      if error.accepted {
        var delivered = pending
        delivered.outcome = passive ? .passive : .sent
        var deliveredState = state
        deliveredState.ledger.append(delivered)
        try await dependencies.saveState(deliveredState)
        recorded = delivered
      } else {
        try await dependencies.saveState(state)
      }
      throw FilterSendFailure(accepted: error.accepted, underlying: error.underlying, recorded: recorded)
    }
    let outcome: OfferWatchLedgerEntry.Outcome
    switch delivery {
    case .accepted: outcome = passive ? .passive : .sent
    case .refused: outcome = .undeliverable
    case .credentialsRefused:
      try await dependencies.saveState(state)
      return nil
    }
    var entry = pending
    entry.outcome = outcome
    var finalState = state
    finalState.ledger.append(entry)
    try await dependencies.saveState(finalState)
    return entry
  }

  enum FilterDelivery { case accepted, refused, credentialsRefused }

  static func deliver(
    _ alert: OfferWatchAlert, pairings: [OfferWatchPairing], passive: Bool,
    dependencies: OfferWatchRuntimeDependencies
  ) async throws -> FilterDelivery {
    var accepted = false
    var credentialsRefused = false
    for pairing in pairings {
      let result: APNsDelivery
      do {
        result = try await dependencies.send(alert, pairing, passive)
      } catch {
        APNsRefusalLogger.log(kind: "filter", pairing: pairing, delivery: nil, log: dependencies.log)
        throw FilterSendFailure(accepted: accepted, underlying: error)
      }
      APNsRefusalLogger.log(kind: "filter", pairing: pairing, delivery: result, log: dependencies.log)
      if result.statusCode == 403 { credentialsRefused = true }
      else if result.accepted { accepted = true }
    }
    if accepted { return .accepted }
    return credentialsRefused ? .credentialsRefused : .refused
  }

  struct FilterSendFailure: Error {
    let accepted: Bool
    let underlying: any Error
    var recorded: OfferWatchLedgerEntry? = nil
  }

  /// Once per local day, like the runner's other self-reports.
  static func reportModelUnavailable(
    state: inout OfferWatchState, pairings: [OfferWatchPairing], now: Date, calendar: Calendar,
    dependencies: OfferWatchRuntimeDependencies
  ) async throws {
    let key = "modelUnavailable"
    if let previous = state.lastStatusAt[key], calendar.isDate(previous, inSameDayAs: now) { return }
    let previous = state.lastStatusAt[key]
    state.lastStatusAt[key] = now
    do { try await dependencies.saveState(state) }
    catch {
      if let previous { state.lastStatusAt[key] = previous } else { state.lastStatusAt.removeValue(forKey: key) }
      throw error
    }
    let report = OfferWatchPayload.status(
      title: "Offer Watch needs attention", body: "The on-device offer filter is unavailable.",
      collapseID: "offer-watch-status-model-unavailable")
    for pairing in pairings {
      do {
        let delivery = try await dependencies.send(report, pairing, true)
        APNsRefusalLogger.log(kind: "status", pairing: pairing, delivery: delivery, log: dependencies.log)
      } catch {
        APNsRefusalLogger.log(kind: "status", pairing: pairing, delivery: nil, log: dependencies.log)
      }
    }
  }
}
