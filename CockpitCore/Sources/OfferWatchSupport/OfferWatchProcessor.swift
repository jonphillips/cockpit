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
    calendar: Calendar = .current
  ) async throws -> Set<String> {
    let dayStart = calendar.startOfDay(for: now)
    var sendsToday = state.ledger.filter {
      ($0.outcome == .sent || $0.outcome == .passive) && $0.recordedAt >= dayStart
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
        // APNs credentials are shared by the watcher. Keep this message eligible for the next
        // poll instead of recording Apple's configuration refusal as a message-level outcome.
        let delivery = try await OfferWatchDeliveryOperations.sendMail(
          alert: alert, pairings: pairings, excluding: &deadPairingIDs,
          passive: passive, send: send, log: log)
        if delivery.credentialsRefused {
          credentialsRefusedThisPoll = true
          continue
        }
        let outcome: OfferWatchLedgerEntry.Outcome = if delivery.accepted {
          passive ? .passive : .sent
        } else {
          .undeliverable
        }
        state.ledger.append(.init(messageID: message.id, recordedAt: now, outcome: outcome))
        if delivery.accepted { sendsToday += 1 }
      }
    }

    await OfferWatchDeliveryOperations.reportDeadTokens(
      deadPairingIDs, pairings: pairings, send: send, log: log)
    return deadPairingIDs
  }

  public func sendHeartbeat(
    state: inout OfferWatchState,
    pairings: [OfferWatchPairing],
    now: Date,
    calendar: Calendar
  ) async {
    let alreadySentToday = state.lastHeartbeatAt.map { calendar.isDate($0, inSameDayAs: now) } ?? false
    guard calendar.component(.hour, from: now) >= 8, !alreadySentToday else { return }
    let since = now.addingTimeInterval(-24 * 60 * 60)
    let recent = state.ledger.filter { $0.recordedAt >= since }
    let screened = recent.count
    let alerts = recent.filter { $0.outcome == .sent || $0.outcome == .passive }.count
    var timeFormat = Date.FormatStyle.dateTime.hour().minute()
    timeFormat.calendar = calendar
    let checkedAt = now.formatted(timeFormat)
    let alert = OfferWatchPayload.status(
      title: "Offer Watch",
      body: "Offer watch: checked \(checkedAt), \(screened) screened, \(alerts) alerts.",
      collapseID: "offer-watch-heartbeat")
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
    if delivered { state.lastHeartbeatAt = now }
  }

  public static let lookbackWindow: TimeInterval = 7 * 24 * 60 * 60
}

private enum OfferWatchDeliveryOperations {
  struct MailResult {
    let accepted: Bool
    let credentialsRefused: Bool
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
        throw error
      }
      APNsRefusalLogger.log(kind: "mail", pairing: pairing, delivery: result, log: log)
      if result.statusCode == 403 { credentialsRefused = true }
      else if result.isDeadToken { deadPairingIDs.insert(pairing.id) }
      else if result.accepted { accepted = true }
    }
    // A message any device accepted is delivered. Retrying it would repeat it on that device.
    return MailResult(accepted: accepted, credentialsRefused: credentialsRefused && !accepted)
  }

  static func reportDeadTokens(
    _ deadPairingIDs: Set<String>,
    pairings: [OfferWatchPairing],
    send: @Sendable (OfferWatchAlert, OfferWatchPairing, Bool) async throws -> APNsDelivery,
    log: @Sendable (String) -> Void
  ) async {
    guard !deadPairingIDs.isEmpty else { return }
    let deadNames = pairings.filter { deadPairingIDs.contains($0.id) }.map(\.name)
    let remaining = pairings.filter { !deadPairingIDs.contains($0.id) }
    let report = OfferWatchAlert(
      title: "Offer Watch", body: "A paired device token was rejected. Pair that device again.",
      collapseID: "offer-watch-status")
    for pairing in remaining {
      do {
        let result = try await send(report, pairing, true)
        APNsRefusalLogger.log(kind: "status", pairing: pairing, delivery: result, log: log)
      } catch {
        APNsRefusalLogger.log(kind: "status", pairing: pairing, delivery: nil, log: log)
      }
    }
    if remaining.isEmpty { log("Offer Watch removed dead pairing(s): \(deadNames.formatted()).") }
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
