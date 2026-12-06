import CockpitCore
import Foundation

public struct WatchedMail: Sendable, Equatable {
  public let id: String
  public let from: String?
  public let subject: String
  public let authenticationResults: String?
  public let internalDate: Date?

  public init(
    id: String, from: String?, subject: String,
    authenticationResults: String?, internalDate: Date?
  ) {
    self.id = id
    self.from = from
    self.subject = subject
    self.authenticationResults = authenticationResults
    self.internalDate = internalDate
  }
}

public struct OfferWatchProcessor: Sendable {
  public var listIDs: @Sendable (String, Date) async throws -> [String]
  public var fetchMessage: @Sendable (String) async throws -> WatchedMail
  public var send: @Sendable (OfferWatchAlert, OfferWatchPairing, Bool) async throws -> APNsDelivery
  public var log: @Sendable (String) -> Void

  public init(
    listIDs: @escaping @Sendable (String, Date) async throws -> [String],
    fetchMessage: @escaping @Sendable (String) async throws -> WatchedMail,
    send: @escaping @Sendable (OfferWatchAlert, OfferWatchPairing, Bool) async throws -> APNsDelivery,
    log: @escaping @Sendable (String) -> Void = { _ in }
  ) {
    self.listIDs = listIDs
    self.fetchMessage = fetchMessage
    self.send = send
    self.log = log
  }

  /// Lists are bounded to the recent window, then known IDs are excluded before any full message read.
  public func poll(
    state: inout OfferWatchState,
    pairings: [OfferWatchPairing],
    now: Date,
    calendar: Calendar = .current,
    persist: @Sendable (OfferWatchState) async throws -> Void = { _ in }
  ) async throws -> Set<String> {
    let dayStart = calendar.startOfDay(for: now)
    var sendsToday = state.ledger.filter {
      ($0.outcome == .sent || $0.outcome == .passive || $0.outcome == .interrupted) && $0.recordedAt >= dayStart
    }.count
    var knownIDs = Set(state.ledger.map(\.messageID))
    var deadPairingIDs = Set<String>()
    var credentialsRefusedThisPoll = false

    for (address, firstSeenAt) in state.senders.sorted(by: { $0.key < $1.key }) {
      let recentWindowStart = now.addingTimeInterval(-Self.lookbackWindow)
      let cutoff = max(firstSeenAt, recentWindowStart)
      let ids = try await listIDs(address, cutoff)
      for id in ids where !knownIDs.contains(id) {
        let message = try await fetchMessage(id)
        guard let internalDate = message.internalDate, internalDate >= cutoff else {
          knownIDs.insert(message.id)
          state.ledger.append(.init(messageID: message.id, recordedAt: now, outcome: .stale))
          continue
        }
        knownIDs.insert(message.id)
        guard OfferWatchState.exactSender(message.from ?? "", equals: address) else {
          state.ledger.append(.init(messageID: message.id, recordedAt: now, outcome: .rejectedAddress))
          continue
        }
        guard OfferWatchState.authenticationPassed(message.authenticationResults, from: message.from) else {
          state.ledger.append(.init(messageID: message.id, recordedAt: now, outcome: .rejectedAuthentication))
          continue
        }

        let passive = sendsToday >= OfferWatchState.dailyInterruptingCap
        let alert = OfferWatchPayload.alert(from: message.from, subject: message.subject, messageID: message.id)
        if credentialsRefusedThisPoll { continue }
        let delivery = try await sendMail(
          message: message, alert: alert, passive: passive, now: now, state: &state, pairings: pairings,
          deadPairingIDs: &deadPairingIDs, persist: persist)
        if delivery.credentialsRefused { credentialsRefusedThisPoll = true }
        if delivery.accepted { sendsToday += 1 }
      }
    }

    return deadPairingIDs
  }

  public static let lookbackWindow: TimeInterval = 7 * 24 * 60 * 60
}

private extension OfferWatchProcessor {
  func sendMail(
    message: WatchedMail, alert: OfferWatchAlert, passive: Bool, now: Date,
    state: inout OfferWatchState, pairings: [OfferWatchPairing],
    deadPairingIDs: inout Set<String>,
    persist: @Sendable (OfferWatchState) async throws -> Void
  ) async throws -> OfferWatchDeliveryOperations.MailResult {
    let ledgerIndex = state.ledger.count
    state.ledger.append(.init(
      messageID: message.id, recordedAt: now, outcome: .sending,
      sender: message.from, subject: message.subject))
    do { try await persist(state) }
    catch {
      state.ledger.remove(at: ledgerIndex)
      throw error
    }
    let delivery: OfferWatchDeliveryOperations.MailResult
    do {
      delivery = try await OfferWatchDeliveryOperations.sendMail(
        alert: alert, pairings: pairings, excluding: &deadPairingIDs,
        passive: passive, send: send, log: log)
    } catch let error as OfferWatchDeliveryOperations.MailSendFailure {
      if error.accepted {
        state.ledger[ledgerIndex].outcome = passive ? .passive : .sent
      } else {
        state.ledger.remove(at: ledgerIndex)
      }
      try await persist(state)
      throw error.underlying
    }
    if delivery.credentialsRefused {
      state.ledger.remove(at: ledgerIndex)
      try await persist(state)
      return delivery
    }
    state.ledger[ledgerIndex].outcome = delivery.accepted
      ? (passive ? .passive : .sent)
      : .undeliverable
    try await persist(state)
    return delivery
  }
}

private enum OfferWatchDeliveryOperations {
  struct MailResult {
    let accepted: Bool
    let credentialsRefused: Bool
  }

  struct MailSendFailure: Error {
    let accepted: Bool
    let underlying: any Error
  }

  static func sendMail(
    alert: OfferWatchAlert,
    pairings: [OfferWatchPairing],
    excluding deadPairingIDs: inout Set<String>,
    passive: Bool,
    send: @Sendable (OfferWatchAlert, OfferWatchPairing, Bool) async throws -> APNsDelivery,
    log: @Sendable (String) -> Void
  ) async throws -> MailResult {
    var accepted = false
    var credentialsRefused = false
    for pairing in pairings where !deadPairingIDs.contains(pairing.id) {
      let result: APNsDelivery
      do {
        result = try await send(alert, pairing, passive)
      } catch {
        APNsRefusalLogger.log(kind: "mail", pairing: pairing, delivery: nil, log: log)
        throw MailSendFailure(accepted: accepted, underlying: error)
      }
      APNsRefusalLogger.log(kind: "mail", pairing: pairing, delivery: result, log: log)
      if result.statusCode == 403 { credentialsRefused = true }
      else if result.isDeadToken { deadPairingIDs.insert(pairing.id) }
      else if result.accepted { accepted = true }
    }
    // A message any device accepted is delivered. Retrying it would repeat it on that device.
    return MailResult(accepted: accepted, credentialsRefused: credentialsRefused && !accepted)
  }

}

public enum OfferWatchPayload {
  public static let maximumTitleCharacters = 60
  public static let maximumBodyCharacters = 120

  public static func alert(from header: String?, subject: String, messageID: String) -> OfferWatchAlert {
    let senderAddress = OfferWatchState.address(from: header) ?? "Unknown sender"
    let senderName = header.flatMap(OfferWatchState.displayName(from:))
    return OfferWatchAlert(
      title: sanitized(senderName ?? senderAddress, maximumCharacters: maximumTitleCharacters),
      body: sanitized(subject, maximumCharacters: maximumBodyCharacters),
      sourceID: messageID)
  }

  public static func status(title: String, body: String, collapseID: String) -> OfferWatchAlert {
    OfferWatchAlert(
      title: sanitized(title, maximumCharacters: maximumTitleCharacters),
      body: sanitized(body, maximumCharacters: maximumBodyCharacters), collapseID: collapseID)
  }

  private static func sanitized(_ value: String, maximumCharacters: Int) -> String {
    let noURLs = value.replacingOccurrences(
      of: "https?://\\S+|www\\.\\S+", with: "", options: .regularExpression)
    let oneLine = noURLs.split(whereSeparator: \.isNewline).joined(separator: " ")
    return String(oneLine.prefix(maximumCharacters)).trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
