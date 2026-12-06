import CockpitCore
import CryptoKit
import Foundation
import GmailDesktopAuth
import LLMClientKit
@testable import OfferWatchSupport
import Testing

@Suite("Offer Watch")
struct OfferWatchTests {
  private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value
    init(_ value: Value) { storage = value }
    func get() -> Value { lock.lock(); defer { lock.unlock() }; return storage }
    func set(_ value: Value) { lock.lock(); defer { lock.unlock() }; storage = value }
    func update(_ body: (inout Value) -> Void) { lock.lock(); defer { lock.unlock() }; body(&storage) }
  }
  private let start = Date(timeIntervalSince1970: 1_800_000_000)
  private var phone: OfferWatchPairing {
    .init(id: "phone", name: "Phone", token: "synthetic", environment: .sandbox)
  }
  private func filterDependencies(
    client: GmailInboxClient,
    evaluator: OfferWatchFilterEvaluator = OfferWatchFilterEvaluator(modelClient: StubModelClient.constant("{}")),
    muted: Set<String> = [], enabled: Bool = false,
    send: @escaping @Sendable (OfferWatchAlert, OfferWatchPairing, Bool) async throws -> APNsDelivery = { _, _, _ in APNsDelivery(statusCode: 200) }
  ) -> OfferWatchRuntimeDependencies {
    OfferWatchRuntimeDependencies(
      accessToken: { "token" }, accountID: { _ in "jon@example.com" },
      watchedAddresses: { WatchedAddressList(addresses: [], source: .local) },
      listIDs: { _, _, _ in [] },
      fetchMessage: { id, _ in WatchedMail(id: id, from: nil, subject: "", authenticationResults: nil, internalDate: nil) },
      send: send, loadState: { OfferWatchState(now: start) }, saveState: { _ in },
      loadPairings: { [phone] }, removePairings: { _ in },
      inboxClient: { _ in client }, filterEvaluator: evaluator,
      mutedAddresses: { muted }, filterAlertsEnabled: { enabled })
  }

  private func filterClient(
    baseline: @escaping @Sendable () async throws -> GmailInboxSnapshot,
    changes: @escaping @Sendable (String, String, Date) async throws -> GmailInboxSnapshot
  ) -> GmailInboxClient {
    GmailInboxClient(currentInbox: baseline, inboxChanges: changes)
  }

  private func filterMessage(id: String = "mail", subject: String = "Tickets on sale") -> GmailInboxMessage {
    GmailInboxMessage(id: id, threadID: "thread", headers: [
      .init(name: "From", value: "offers@example.com"),
      .init(name: "Subject", value: subject),
      .init(name: "List-Unsubscribe", value: "<mailto:leave@example.com>"),
    ], bodyPlainText: "Limited seats available")
  }

  @Test("Authentication requires Google's result and an aligned passing domain")
  func authentication() {
    #expect(OfferWatchState.authenticationPassed(
      "mx.google.com; dkim=pass header.d=mail.example.com; spf=fail", from: "offers@example.com"))
    #expect(OfferWatchState.authenticationPassed(
      "mx.google.com; dmarc=pass header.from=example.com", from: "offers@example.com"))
    #expect(OfferWatchState.authenticationPassed(
      "mx.google.com; spf=pass smtp.mailfrom=sub.example.com", from: "offers@example.com"))
    #expect(!OfferWatchState.authenticationPassed(
      "mx.google.com; dkim=pass header.d=attacker.test; spf=fail", from: "offers@example.com"))
    #expect(!OfferWatchState.authenticationPassed(
      "forged.test; dkim=pass header.d=example.com", from: "offers@example.com"))
    #expect(OfferWatchState.authenticationPassed(
      "mx.google.com;\r\n\tdkim=pass header.i=@example.com", from: "offers@example.com"))
  }

  @Test("Filter gate requires bulk mail and one scarcity marker")
  func filterGate() {
    let bulk = GmailInboxMessage(id: "bulk", threadID: "t", headers: [
      .init(name: "List-Unsubscribe", value: "<mailto:leave@example.com>"),
    ])
    let ordinary = GmailInboxMessage(id: "ordinary", threadID: "t", headers: [])
    #expect(OfferWatchFilterGate.isBulk(bulk))
    #expect(!OfferWatchFilterGate.isBulk(ordinary))
    #expect(OfferWatchFilterGate.matches(subject: "Reservations are OPEN", text: ""))
    #expect(OfferWatchFilterGate.matches(subject: "Dinner", text: "Only a limited number remain"))
    #expect(!OfferWatchFilterGate.matches(subject: "Your reservation is confirmed", text: "We look forward to seeing you"))
  }

  @Test("Filter evidence accepts whitespace and case changes but requires a verbatim phrase")
  func filterEvidenceValidation() {
    #expect(OfferWatchFilterGate.evidence("Tickets  on sale", appearsIn: "Get TICKETS\non sale today"))
    #expect(!OfferWatchFilterGate.evidence("tickets available", appearsIn: "Tickets are now available"))
    #expect(!OfferWatchFilterGate.evidence("  ", appearsIn: "Any email"))
  }

  @Test("Filter evaluator distinguishes unavailable model and decodes structured output")
  func filterEvaluator() async {
    let unavailable = OfferWatchFilterEvaluator(modelClient: StubModelClient { _ in
      throw ModelClientError.onDeviceUnavailable
    })
    if case .modelUnavailable = await unavailable.evaluate(subject: "Tasting", text: "Limited seats") {} else {
      Issue.record("Expected modelUnavailable outcome")
    }
    let client = StubModelClient.constant(#"{"isScarceOffer":true,"kind":"dinner","title":"Winemaker dinner","when":"Friday","deadline":"Today","evidence":"Limited seats"}"#)
    let evaluator = OfferWatchFilterEvaluator(modelClient: client)
    if case let .verdict(value) = await evaluator.evaluate(subject: "Dinner", text: "Limited seats") {
      #expect(value.isScarceOffer)
      #expect(value.kind == "dinner")
    } else { Issue.record("Expected a decoded verdict") }
  }

  @Test("First filter poll stores a baseline only")
  func filterBaselineOnly() async throws {
    let calls = LockedBox(0)
    let client = filterClient(
      baseline: { .init(accountID: "jon@example.com", historyID: "h1", messages: [self.filterMessage()]) },
      changes: { _, _, _ in Issue.record("Baseline must not call history."); throw CancellationError() })
    let evaluator = OfferWatchFilterEvaluator(modelClient: StubModelClient { _ in
      calls.update { $0 += 1 }; return ModelResponse(text: "{}")
    })
    var state = OfferWatchState(now: start)
    try await OfferWatchFilterPolling.poll(state: &state, pairings: [phone], accountID: "jon@example.com",
      token: "token", now: start, calendar: .current,
      dependencies: filterDependencies(client: client, evaluator: evaluator))
    #expect(state.historyID == "h1")
    #expect(state.promotionsSince == start)
    #expect(state.ledger.isEmpty)
    #expect(calls.get() == 0)
  }

  @Test("Muted filter sender is ledgered before model and delivery")
  func mutedFilterSenderSkipsModel() async throws {
    let calls = LockedBox(0)
    let sends = LockedBox(0)
    let client = filterClient(
      baseline: { .init(accountID: "jon@example.com", historyID: "h0", messages: []) },
      changes: { _, _, _ in .init(accountID: "jon@example.com", historyID: "h2", messages: [self.filterMessage()]) })
    let evaluator = OfferWatchFilterEvaluator(modelClient: StubModelClient { _ in
      calls.update { $0 += 1 }; return ModelResponse(text: "{}")
    })
    let dependencies = filterDependencies(client: client, evaluator: evaluator, muted: ["offers@example.com"], enabled: true,
      send: { _, _, _ in sends.update { $0 += 1 }; return APNsDelivery(statusCode: 200) })
    var state = OfferWatchState(now: start)
    state.historyID = "h1"; state.promotionsSince = start
    try await OfferWatchFilterPolling.poll(state: &state, pairings: [phone], accountID: "jon@example.com",
      token: "token", now: start, calendar: .current, dependencies: dependencies)
    #expect(calls.get() == 0)
    #expect(sends.get() == 0)
    #expect(state.ledger.map(\.outcome) == [.muted])
    #expect(state.historyID == "h2")
  }

  @Test("A failed read holds the cursor; recorded IDs do not create a second ledger row")
  func filterCursorRetry() async throws {
    let count = LockedBox(0)
    let client = filterClient(
      baseline: { .init(accountID: "jon@example.com", historyID: "h0", messages: []) },
      changes: { _, _, _ in
        count.update { $0 += 1 }
        return .init(accountID: "jon@example.com", historyID: "h2", messages: [self.filterMessage()],
          failures: count.get() == 1 ? [.init(messageID: "failed", description: "temporary")] : [])
      })
    let evaluator = OfferWatchFilterEvaluator(modelClient: StubModelClient.constant(#"{"isScarceOffer":false,"kind":"none","title":"","when":"","deadline":"","evidence":"Limited seats"}"#))
    var state = OfferWatchState(now: start)
    state.historyID = "h1"; state.promotionsSince = start
    let dependencies = filterDependencies(client: client, evaluator: evaluator)
    try await OfferWatchFilterPolling.poll(state: &state, pairings: [phone], accountID: "jon@example.com",
      token: "token", now: start, calendar: .current, dependencies: dependencies)
    #expect(state.historyID == "h1")
    try await OfferWatchFilterPolling.poll(state: &state, pairings: [phone], accountID: "jon@example.com",
      token: "token", now: start, calendar: .current, dependencies: dependencies)
    #expect(state.historyID == "h2")
    #expect(state.ledger.map(\.messageID) == ["mail"])
  }

  @Test("Expired filter history re-baselines and records a cursor gap")
  func expiredFilterCursor() async throws {
    let client = filterClient(
      baseline: { .init(accountID: "jon@example.com", historyID: "h3", messages: []) },
      changes: { _, _, _ in throw GmailInboxHistoryError.expiredCursor })
    var state = OfferWatchState(now: start)
    state.historyID = "h1"; state.promotionsSince = start
    try await OfferWatchFilterPolling.poll(state: &state, pairings: [phone], accountID: "jon@example.com",
      token: "token", now: start.addingTimeInterval(120), calendar: .current,
      dependencies: filterDependencies(client: client))
    #expect(state.historyID == "h3")
    #expect(state.cursorGaps == [start.addingTimeInterval(120)])
  }

  @Test("Filter stays silent by default and enabled alerts use the daily passive cap")
  func filterAlertSwitchAndCap() async throws {
    let client = filterClient(
      baseline: { .init(accountID: "jon@example.com", historyID: "h0", messages: []) },
      changes: { _, _, _ in .init(accountID: "jon@example.com", historyID: "h2", messages: [self.filterMessage()]) })
    let evaluator = OfferWatchFilterEvaluator(modelClient: StubModelClient.constant(
      #"{"isScarceOffer":true,"kind":"dinner","title":"Winemaker dinner","when":"Friday","deadline":"Today","evidence":"Limited seats"}"#))
    let sent = LockedBox<[Bool]>([])
    let send: @Sendable (OfferWatchAlert, OfferWatchPairing, Bool) async throws -> APNsDelivery = { _, _, passive in
      sent.update { $0.append(passive) }
      return APNsDelivery(statusCode: 200)
    }
    var silent = OfferWatchState(now: start)
    silent.historyID = "h1"; silent.promotionsSince = start
    try await OfferWatchFilterPolling.poll(state: &silent, pairings: [phone], accountID: "jon@example.com",
      token: "token", now: start, calendar: .current,
      dependencies: filterDependencies(client: client, evaluator: evaluator, send: send))
    #expect(sent.get().isEmpty)
    #expect(silent.ledger.last?.outcome == .filterWouldAlert)

    var enabled = OfferWatchState(now: start)
    enabled.historyID = "h1"; enabled.promotionsSince = start
    enabled.ledger = (0..<OfferWatchState.dailyInterruptingCap).map {
      .init(messageID: "watched-\($0)", recordedAt: start, outcome: .sent)
    }
    try await OfferWatchFilterPolling.poll(state: &enabled, pairings: [phone], accountID: "jon@example.com",
      token: "token", now: start, calendar: .current,
      dependencies: filterDependencies(client: client, evaluator: evaluator, enabled: true, send: send))
    #expect(sent.get() == [true])
    #expect(enabled.ledger.last?.outcome == .passive)
  }

  @Test("The filter leaves a watched sender's mail to the Watched route")
  func filterSkipsWatchedSenders() async throws {
    let client = filterClient(
      baseline: { .init(accountID: "jon@example.com", historyID: "h0", messages: []) },
      changes: { _, _, _ in .init(accountID: "jon@example.com", historyID: "h2", messages: [self.filterMessage()]) })
    let calls = LockedBox(0)
    let evaluator = OfferWatchFilterEvaluator(modelClient: StubModelClient { _ in
      calls.update { $0 += 1 }
      throw ModelClientError.onDeviceUnavailable
    })
    var state = OfferWatchState(now: start)
    state.historyID = "h1"; state.promotionsSince = start
    state.senders["offers@example.com"] = start
    try await OfferWatchFilterPolling.poll(state: &state, pairings: [phone], accountID: "jon@example.com",
      token: "token", now: start, calendar: .current,
      dependencies: filterDependencies(client: client, evaluator: evaluator))
    #expect(state.ledger.isEmpty)
    #expect(calls.get() == 0)
    #expect(state.historyID == "h2")
  }

  @Test("modelUnavailable is recorded per message, the loop continues, and the self-report is daily")
  func filterModelUnavailableReportsOncePerDay() async throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let client = filterClient(
      baseline: { .init(accountID: "jon@example.com", historyID: "h0", messages: []) },
      changes: { _, _, _ in .init(accountID: "jon@example.com", historyID: "h2", messages: [
        self.filterMessage(id: "a"), self.filterMessage(id: "b"),
      ]) })
    let evaluator = OfferWatchFilterEvaluator(modelClient: StubModelClient { _ in
      throw ModelClientError.onDeviceUnavailable
    })
    let sent = LockedBox(0)
    let send: @Sendable (OfferWatchAlert, OfferWatchPairing, Bool) async throws -> APNsDelivery = { _, _, _ in
      sent.update { $0 += 1 }
      return APNsDelivery(statusCode: 200)
    }
    var state = OfferWatchState(now: start)
    state.historyID = "h1"; state.promotionsSince = start
    try await OfferWatchFilterPolling.poll(state: &state, pairings: [phone], accountID: "jon@example.com",
      token: "token", now: start, calendar: calendar,
      dependencies: filterDependencies(client: client, evaluator: evaluator, send: send))
    #expect(state.ledger.map(\.outcome) == [.modelUnavailable, .modelUnavailable])
    #expect(sent.get() == 1)

    state.ledger = []
    try await OfferWatchFilterPolling.poll(state: &state, pairings: [phone], accountID: "jon@example.com",
      token: "token", now: start.addingTimeInterval(120), calendar: calendar,
      dependencies: filterDependencies(client: client, evaluator: evaluator, send: send))
    #expect(sent.get() == 1)
  }

  @Test("An enabled filter alert refused with 403 holds the cursor, then sends the mail payload")
  func filterCredentialRefusalRetries() async throws {
    let client = filterClient(
      baseline: { .init(accountID: "jon@example.com", historyID: "h0", messages: []) },
      changes: { _, _, _ in .init(accountID: "jon@example.com", historyID: "h2", messages: [self.filterMessage()]) })
    let evaluator = OfferWatchFilterEvaluator(modelClient: StubModelClient.constant(
      #"{"isScarceOffer":true,"kind":"dinner","title":"Winemaker dinner","when":"Friday","deadline":"Today","evidence":"Limited seats"}"#))
    var state = OfferWatchState(now: start)
    state.historyID = "h1"; state.promotionsSince = start
    try await OfferWatchFilterPolling.poll(state: &state, pairings: [phone], accountID: "jon@example.com",
      token: "token", now: start, calendar: .current,
      dependencies: filterDependencies(client: client, evaluator: evaluator, enabled: true) { _, _, _ in
        APNsDelivery(statusCode: 403, reason: "InvalidProviderToken")
      })
    #expect(state.ledger.isEmpty)
    #expect(state.historyID == "h1")

    let alerts = LockedBox<[OfferWatchAlert]>([])
    try await OfferWatchFilterPolling.poll(state: &state, pairings: [phone], accountID: "jon@example.com",
      token: "token", now: start.addingTimeInterval(120), calendar: .current,
      dependencies: filterDependencies(client: client, evaluator: evaluator, enabled: true) { alert, _, _ in
        alerts.update { $0.append(alert) }
        return APNsDelivery(statusCode: 200)
      })
    #expect(state.ledger.map(\.outcome) == [.sent])
    #expect(state.historyID == "h2")
    #expect(alerts.get().first?.sourceID == "mail")
  }

  @Test("Enabled filter alerts persist sending before APNs and sent after acceptance")
  func filterAlertPersistsBeforeDelivery() async throws {
    let client = filterClient(
      baseline: { .init(accountID: "jon@example.com", historyID: "h0", messages: []) },
      changes: { _, _, _ in .init(accountID: "jon@example.com", historyID: "h2", messages: [self.filterMessage()]) })
    let evaluator = OfferWatchFilterEvaluator(modelClient: StubModelClient.constant(
      #"{"isScarceOffer":true,"kind":"dinner","title":"Winemaker dinner","when":"Friday","deadline":"Today","evidence":"Limited seats"}"#))
    let latest = LockedBox<OfferWatchState?>(nil)
    let events = LockedBox<[String]>([])
    var dependencies = filterDependencies(client: client, evaluator: evaluator, enabled: true) { alert, _, _ in
      #expect(latest.get()?.ledger.last?.outcome == .sending)
      #expect(latest.get()?.ledger.last?.messageID == alert.sourceID)
      events.update { $0.append("send") }
      return APNsDelivery(statusCode: 200)
    }
    dependencies.saveState = { saved in
      latest.set(saved)
      events.update { $0.append("save-\(saved.ledger.last?.outcome.rawValue ?? "none")") }
    }
    var state = OfferWatchState(now: start)
    state.historyID = "h1"; state.promotionsSince = start
    try await OfferWatchFilterPolling.poll(state: &state, pairings: [phone], accountID: "jon@example.com",
      token: "token", now: start, calendar: .current, dependencies: dependencies)
    #expect(events.get() == ["save-sending", "send", "save-sent"])
    #expect(state.ledger.last?.outcome == .sent)
  }

  @Test("A filter save failure after APNs acceptance keeps the message known for the next poll")
  func filterPostSendSaveFailureCannotDuplicate() async throws {
    let client = filterClient(
      baseline: { .init(accountID: "jon@example.com", historyID: "h0", messages: []) },
      changes: { _, _, _ in .init(accountID: "jon@example.com", historyID: "h2", messages: [self.filterMessage()]) })
    let evaluator = OfferWatchFilterEvaluator(modelClient: StubModelClient.constant(
      #"{"isScarceOffer":true,"kind":"dinner","title":"Winemaker dinner","when":"Friday","deadline":"Today","evidence":"Limited seats"}"#))
    let saveCount = LockedBox(0)
    let sends = LockedBox(0)
    var dependencies = filterDependencies(client: client, evaluator: evaluator, enabled: true) { _, _, _ in
      sends.update { $0 += 1 }
      return APNsDelivery(statusCode: 200)
    }
    dependencies.saveState = { _ in
      let count = saveCount.get() + 1
      saveCount.set(count)
      if count == 2 { throw URLError(.cannotWriteToFile) }
    }
    var state = OfferWatchState(now: start)
    state.historyID = "h1"; state.promotionsSince = start
    do {
      try await OfferWatchFilterPolling.poll(state: &state, pairings: [phone], accountID: "jon@example.com",
        token: "token", now: start, calendar: .current, dependencies: dependencies)
      Issue.record("Expected the final filter state save to fail")
    } catch {}
    #expect(state.ledger.last?.outcome == .sent)
    #expect(sends.get() == 1)

    try await OfferWatchFilterPolling.poll(state: &state, pairings: [phone], accountID: "jon@example.com",
      token: "token", now: start.addingTimeInterval(120), calendar: .current, dependencies: dependencies)
    #expect(sends.get() == 1)
  }

  @Test("A throwing filter send still attempts every remaining pairing")
  func filterSendThrowContinuesPairings() async throws {
    let client = filterClient(
      baseline: { .init(accountID: "jon@example.com", historyID: "h0", messages: []) },
      changes: { _, _, _ in .init(accountID: "jon@example.com", historyID: "h2", messages: [self.filterMessage()]) })
    let evaluator = OfferWatchFilterEvaluator(modelClient: StubModelClient.constant(
      #"{"isScarceOffer":true,"kind":"dinner","title":"Winemaker dinner","when":"Friday","deadline":"Today","evidence":"Limited seats"}"#))
    let tablet = OfferWatchPairing(id: "tablet", name: "Tablet", token: "tablet-token", environment: .production)
    let attempted = LockedBox<[String]>([])
    var dependencies = filterDependencies(client: client, evaluator: evaluator, enabled: true) { _, pairing, _ in
      attempted.update { $0.append(pairing.id) }
      if pairing.id == phone.id { throw URLError(.cannotConnectToHost) }
      return APNsDelivery(statusCode: 200)
    }
    dependencies.saveState = { _ in }
    var state = OfferWatchState(now: start)
    state.historyID = "h1"; state.promotionsSince = start
    try await OfferWatchFilterPolling.poll(state: &state, pairings: [phone, tablet], accountID: "jon@example.com",
      token: "token", now: start, calendar: .current, dependencies: dependencies)
    #expect(attempted.get() == [phone.id, tablet.id])
    #expect(state.ledger.last?.outcome == .sent)
  }

  @Test("A failing filter route doesn't stop the poll or back off Watched alerts")
  func filterFailureIsIsolated() async {
    let saved = LockedBox<OfferWatchState?>(nil)
    let lines = LockedBox<[String]>([])
    var seeded = OfferWatchState(now: start)
    seeded.historyID = "h1"; seeded.promotionsSince = start
    let initial = seeded
    let client = filterClient(
      baseline: { .init(accountID: "jon@example.com", historyID: "h0", messages: []) },
      changes: { _, _, _ in throw URLError(.timedOut) })
    let dependencies = OfferWatchRuntimeDependencies(
      accessToken: { "token" }, accountID: { _ in "jon@example.com" },
      watchedAddresses: { WatchedAddressList(addresses: [], source: .local) },
      listIDs: { _, _, _ in [] },
      fetchMessage: { id, _ in WatchedMail(id: id, from: nil, subject: "", authenticationResults: nil, internalDate: nil) },
      send: { _, _, _ in APNsDelivery(statusCode: 200) }, loadState: { initial }, saveState: { saved.set($0) },
      loadPairings: { [phone] }, removePairings: { _ in }, now: { start },
      sleep: { _ in throw CancellationError() }, log: { line in lines.update { $0.append(line) } },
      inboxClient: { _ in client })
    await OfferWatchRunner(
      configuration: .init(hasClientPath: true, hasAPNsKey: true, hasAPNsIdentity: true),
      dependencies: dependencies).run()
    #expect(saved.get() != nil)
    #expect(lines.get().contains { $0.contains("filter route failed") })
    #expect(!lines.get().contains { $0.contains("transient failure") })
  }

  @Test("New sender old mail is rejected and known message IDs are never fetched")
  func recentWindowAndKnownIDs() async throws {
    var state = OfferWatchState(now: start)
    state.senders["offers@example.com"] = start.addingTimeInterval(-3600)
    state.ledger = [.init(messageID: "known", recordedAt: start, outcome: .sent)]
    let fetched = LockedBox<[String]>([])
    let ids = ["known", "old", "fresh"]
    let processor = OfferWatchProcessor(
      listIDs: { _, cutoff in
        #expect(cutoff == start.addingTimeInterval(-3600))
        return ids
      },
      fetchMessage: { id in
        fetched.update { $0.append(id) }
        return WatchedMail(
          id: id, from: "Club <offers@example.com>", subject: "Offer",
          authenticationResults: "mx.google.com; dkim=pass header.d=example.com",
          internalDate: id == "old" ? start.addingTimeInterval(-OfferWatchProcessor.lookbackWindow - 1) : start)
      },
      send: { _, _, _ in APNsDelivery(statusCode: 200) })
    _ = try await processor.poll(state: &state, pairings: [phone], now: start)
    #expect(fetched.get() == ["old", "fresh"])
    #expect(state.ledger.map(\.messageID) == ["known", "old", "fresh"])
    #expect(state.ledger.first(where: { $0.messageID == "old" })?.outcome == .stale)
  }

  @Test("Each watched mail row is saved as sending before APNs, then finalized")
  func watchedSendPersistsBeforeDelivery() async throws {
    var state = OfferWatchState(now: start)
    state.senders["offers@example.com"] = start
    let latest = LockedBox<OfferWatchState?>(nil)
    let events = LockedBox<[String]>([])
    let processor = OfferWatchProcessor(
      listIDs: { _, _ in ["mail-order"] },
      fetchMessage: { id in WatchedMail(
        id: id, from: "Club <offers@example.com>", subject: "Today only",
        authenticationResults: "mx.google.com; dkim=pass header.d=example.com", internalDate: start)
      },
      send: { alert, _, _ in
        #expect(latest.get()?.ledger.last?.outcome == .sending)
        #expect(latest.get()?.ledger.last?.messageID == alert.sourceID)
        events.update { $0.append("send") }
        return APNsDelivery(statusCode: 200)
      })
    _ = try await processor.poll(state: &state, pairings: [phone], now: start) { saved in
      latest.set(saved)
      events.update { $0.append("save-\(saved.ledger.last?.outcome.rawValue ?? "none")") }
    }
    #expect(events.get() == ["save-sending", "send", "save-sent"])
    #expect(state.ledger.last?.outcome == .sent)
  }

  @Test("A failed pre-send save prevents APNs delivery")
  func failedPreSendSaveDoesNotSend() async throws {
    var state = OfferWatchState(now: start)
    state.senders["offers@example.com"] = start
    let sends = LockedBox(0)
    let processor = OfferWatchProcessor(
      listIDs: { _, _ in ["mail-save-failure"] },
      fetchMessage: { id in WatchedMail(
        id: id, from: "offers@example.com", subject: "Offer",
        authenticationResults: "mx.google.com; dkim=pass header.d=example.com", internalDate: start)
      },
      send: { _, _, _ in sends.update { $0 += 1 }; return APNsDelivery(statusCode: 200) })
    do {
      _ = try await processor.poll(state: &state, pairings: [phone], now: start) { _ in throw URLError(.cannotWriteToFile) }
      Issue.record("Expected the pre-send save to fail")
    } catch {}
    #expect(sends.get() == 0)
  }

  @Test("A persisted sending row becomes interrupted on restart and is never sent again")
  func sendingRowInterruptedOnStartup() async {
    var initial = OfferWatchState(now: start)
    initial.senders["offers@example.com"] = start
    initial.lastHeartbeatAt = start
    initial.ledger = [
      .init(messageID: "sent-before-crash", recordedAt: start, outcome: .sent),
      .init(messageID: "crashed-during-send", recordedAt: start, outcome: .sending,
        sender: "offers@example.com", subject: "Maybe delivered"),
    ]
    let state = LockedBox(initial)
    let sends = LockedBox(0)
    let saveCount = LockedBox(0)
    let dependencies = OfferWatchRuntimeDependencies(
      accessToken: { "token" }, accountID: { _ in "jon@example.com" },
      watchedAddresses: { WatchedAddressList(addresses: ["offers@example.com"], source: .local) },
      listIDs: { _, _, _ in ["sent-before-crash", "crashed-during-send"] },
      fetchMessage: { _, _ in Issue.record("Known messages must not be fetched"); throw CancellationError() },
      send: { _, _, _ in sends.update { $0 += 1 }; return APNsDelivery(statusCode: 200) },
      loadState: { state.get() }, saveState: { saved in
        let count = saveCount.get() + 1
        saveCount.set(count)
        if count == 1 { throw URLError(.cannotWriteToFile) }
        state.set(saved)
      }, loadPairings: { [phone] },
      removePairings: { _ in }, now: { start }, sleep: { _ in throw CancellationError() })
    await OfferWatchRunner(
      configuration: .init(hasClientPath: true, hasAPNsKey: true, hasAPNsIdentity: true),
      dependencies: dependencies).run()
    #expect(state.get().ledger.map(\.outcome) == [.sent, .interrupted])
    #expect(state.get().ledger.last?.messageID == "crashed-during-send")
    #expect(sends.get() == 0)
    #expect(saveCount.get() >= 2)
  }

  @Test("A fresh sender baseline prevents old mail from being listed")
  func newSenderBaseline() async throws {
    let firstSeen = start.addingTimeInterval(-60)
    var state = OfferWatchState(now: start)
    state.senders["offers@example.com"] = firstSeen
    let processor = OfferWatchProcessor(
      listIDs: { _, cutoff in #expect(cutoff == firstSeen); return [] },
      fetchMessage: { _ in Issue.record("No IDs should be fetched"); throw CancellationError() },
      send: { _, _, _ in APNsDelivery(statusCode: 200) })
    _ = try await processor.poll(state: &state, pairings: [phone], now: start)
  }

  @Test("The 90-day ledger prune cannot make a 91-day-old message alert again")
  func prunedMessageDoesNotRealert() async throws {
    let now = start.addingTimeInterval(91 * 24 * 60 * 60)
    var state = OfferWatchState(now: start)
    state.senders["offers@example.com"] = start
    state.ledger = [.init(messageID: "old-mail", recordedAt: start, outcome: .sent)]
    state.reconcile(addresses: ["offers@example.com"], now: now)
    let queriedAfter = LockedBox<Date?>(nil)
    let sends = LockedBox(0)
    let processor = OfferWatchProcessor(
      listIDs: { _, cutoff in queriedAfter.set(cutoff); return ["old-mail"] },
      fetchMessage: { _ in
        WatchedMail(id: "old-mail", from: "offers@example.com", subject: "Old",
          authenticationResults: "mx.google.com; dkim=pass header.d=example.com", internalDate: start)
      },
      send: { _, _, _ in sends.update { $0 += 1 }; return APNsDelivery(statusCode: 200) })
    _ = try await processor.poll(state: &state, pairings: [phone], now: now)
    #expect(queriedAfter.get() == now.addingTimeInterval(-OfferWatchProcessor.lookbackWindow))
    #expect(sends.get() == 0)
    #expect(state.ledger.contains { $0.messageID == "old-mail" && $0.outcome == .stale })
  }

  @Test("Authentication also requires the exact sender address")
  func exactSender() {
    #expect(OfferWatchState.exactSender("Dinner Club <offers@example.com>", equals: "offers@example.com"))
    #expect(!OfferWatchState.exactSender("Dinner Club <spoof@example.com>", equals: "offers@example.com"))
  }

  @Test("Payload sanitizes URL and newlines and applies title and body caps")
  func payloadBuilder() {
    let alert = OfferWatchPayload.alert(
      from: "A Very Long Club Name That Is More Than Sixty Characters <offers@example.com>",
      subject: "Reservations https://example.com\n" + String(repeating: "x", count: 150), messageID: "abc123")
    #expect(alert.title.count <= 60)
    #expect(alert.body.count <= 120)
    #expect(!alert.body.contains("http"))
    #expect(!alert.body.contains("\n"))
    #expect(OfferWatchPayload.alert(from: "offers@example.com", subject: "Offer", messageID: "1").title == "offers@example.com")
  }

  @Test("A lone dead pairing is removed and the message is ledgered undeliverable")
  func loneDeadPairing() async throws {
    var state = OfferWatchState(now: start)
    state.senders["offers@example.com"] = start
    let reads = LockedBox(0)
    let mail = WatchedMail(
      id: "mail-1", from: "offers@example.com", subject: "Offer",
      authenticationResults: "mx.google.com; dkim=pass header.d=example.com", internalDate: start)
    let processor = OfferWatchProcessor(
      listIDs: { _, _ in ["mail-1"] },
      fetchMessage: { _ in reads.update { $0 += 1 }; return mail },
      send: { _, _, _ in APNsDelivery(statusCode: 410) })
    let removed = try await processor.poll(state: &state, pairings: [phone], now: start)
    #expect(removed == ["phone"])
    #expect(state.ledger.last?.outcome == .undeliverable)
    _ = try await processor.poll(state: &state, pairings: [], now: start.addingTimeInterval(120))
    #expect(reads.get() == 1)
  }

  @Test("Dead pairings are removed before the persisted dead-token status is sent")
  func deadPairingRemovalPrecedesStatus() async {
    var initial = OfferWatchState(now: start)
    initial.senders["offers@example.com"] = start
    let state = LockedBox(initial)
    let events = LockedBox<[String]>([])
    let mail = WatchedMail(
      id: "dead-token-mail", from: "offers@example.com", subject: "Offer",
      authenticationResults: "mx.google.com; dkim=pass header.d=example.com", internalDate: start)
    let tablet = OfferWatchPairing(id: "tablet", name: "Tablet", token: "tablet-token", environment: .production)
    let dependencies = OfferWatchRuntimeDependencies(
      accessToken: { "token" }, accountID: { _ in "jon@example.com" },
      watchedAddresses: { WatchedAddressList(addresses: ["offers@example.com"], source: .local) },
      listIDs: { _, _, _ in [mail.id] }, fetchMessage: { _, _ in mail },
      send: { alert, pairing, _ in
        if alert.sourceID == mail.id {
          return APNsDelivery(statusCode: pairing.id == phone.id ? 410 : 200)
        }
        #expect(state.get().lastStatusAt["deadToken"] == start)
        events.update { $0.append("status") }
        return APNsDelivery(statusCode: 200)
      },
      loadState: { state.get() },
      saveState: { saved in
        state.set(saved)
        if saved.lastStatusAt["deadToken"] != nil { events.update { $0.append("save-status") } }
      },
      loadPairings: { [phone, tablet] }, removePairings: { _ in events.update { $0.append("remove") } },
      now: { start }, sleep: { _ in throw CancellationError() })
    await OfferWatchRunner(
      configuration: .init(hasClientPath: true, hasAPNsKey: true, hasAPNsIdentity: true),
      dependencies: dependencies).run()
    #expect(Array(events.get().prefix(3)) == ["remove", "save-status", "status"])
  }

  @Test("A 403 is logged without its token and leaves the message eligible for the next poll")
  func refusedCredentialsRetry() async throws {
    var state = OfferWatchState(now: start)
    state.senders["offers@example.com"] = start
    let mail = WatchedMail(
      id: "mail-403", from: "offers@example.com", subject: "Offer",
      authenticationResults: "mx.google.com; dkim=pass header.d=example.com", internalDate: start)
    let additionalMail = WatchedMail(
      id: "mail-403-second", from: "offers@example.com", subject: "Second offer",
      authenticationResults: "mx.google.com; dkim=pass header.d=example.com", internalDate: start)
    let lines = LockedBox<[String]>([])
    let sendCount = LockedBox(0)
    let processor = OfferWatchProcessor(
      listIDs: { _, _ in ["mail-403", "mail-403-second"] },
      fetchMessage: { $0 == mail.id ? mail : additionalMail },
      send: { _, _, _ in
        sendCount.update { $0 += 1 }
        return APNsDelivery(statusCode: 403, reason: "InvalidProviderToken", apnsID: "request-1")
      },
      log: { line in lines.update { $0.append(line) } })
    _ = try await processor.poll(state: &state, pairings: [phone], now: start)
    #expect(state.ledger.isEmpty)
    #expect(lines.get().count == 1)
    #expect(sendCount.get() == 1)
    #expect(lines.get()[0].contains("kind=mail pairing=Phone environment=sandbox status=403"))
    #expect(lines.get()[0].contains("reason=InvalidProviderToken apns-id=request-1"))
    #expect(!lines.get()[0].contains(phone.token))

    let retry = OfferWatchProcessor(
      listIDs: { _, _ in ["mail-403", "mail-403-second"] },
      fetchMessage: { $0 == mail.id ? mail : additionalMail },
      send: { _, _, _ in APNsDelivery(statusCode: 200) })
    _ = try await retry.poll(state: &state, pairings: [phone], now: start.addingTimeInterval(120))
    #expect(state.ledger.map(\.messageID) == ["mail-403", "mail-403-second"])
    #expect(state.ledger.last?.outcome == .sent)
  }

  @Test("A 403 on one device doesn't hold back mail another device accepted")
  func partialCredentialRefusalIsDelivered() async throws {
    var state = OfferWatchState(now: start)
    state.senders["offers@example.com"] = start
    let mail = WatchedMail(
      id: "mail-split", from: "offers@example.com", subject: "Offer",
      authenticationResults: "mx.google.com; dkim=pass header.d=example.com", internalDate: start)
    let tablet = OfferWatchPairing(id: "tablet", name: "Tablet", token: "tablet-token", environment: .production)
    let sent = LockedBox<[String]>([])
    let processor = OfferWatchProcessor(
      listIDs: { _, _ in ["mail-split"] }, fetchMessage: { _ in mail },
      send: { _, pairing, _ in
        sent.update { $0.append(pairing.id) }
        return APNsDelivery(statusCode: pairing.id == "tablet" ? 200 : 403, reason: "BadEnvironmentKeyInToken")
      })
    _ = try await processor.poll(state: &state, pairings: [phone, tablet], now: start)
    #expect(sent.get() == [phone.id, "tablet"])
    #expect(state.ledger.map(\.messageID) == ["mail-split"])
    #expect(state.ledger.last?.outcome == .sent)

    _ = try await processor.poll(state: &state, pairings: [phone, tablet], now: start.addingTimeInterval(120))
    #expect(sent.get().count == 2)
  }

  @Test("A non-403 refusal logs and records the mail as undeliverable")
  func refusedMailIsUndeliverable() async throws {
    var state = OfferWatchState(now: start)
    state.senders["offers@example.com"] = start
    let mail = WatchedMail(
      id: "mail-400", from: "offers@example.com", subject: "Offer",
      authenticationResults: "mx.google.com; dkim=pass header.d=example.com", internalDate: start)
    let lines = LockedBox<[String]>([])
    let processor = OfferWatchProcessor(
      listIDs: { _, _ in ["mail-400"] }, fetchMessage: { _ in mail },
      send: { _, _, _ in APNsDelivery(statusCode: 400, reason: "BadPayload", apnsID: "request-2") },
      log: { line in lines.update { $0.append(line) } })
    _ = try await processor.poll(state: &state, pairings: [phone], now: start)
    #expect(state.ledger.last?.outcome == .undeliverable)
    #expect(lines.get().count == 1)
    #expect(lines.get()[0].contains("status=400 reason=BadPayload apns-id=request-2"))
    #expect(!lines.get()[0].contains(phone.token))
  }

  @Test("A thrown mail send is logged without exposing transport details and remains retryable")
  func thrownMailSendIsRetryable() async throws {
    var state = OfferWatchState(now: start)
    state.senders["offers@example.com"] = start
    let mail = WatchedMail(
      id: "mail-transport", from: "offers@example.com", subject: "Offer",
      authenticationResults: "mx.google.com; dkim=pass header.d=example.com", internalDate: start)
    let lines = LockedBox<[String]>([])
    let processor = OfferWatchProcessor(
      listIDs: { _, _ in ["mail-transport"] }, fetchMessage: { _ in mail },
      send: { _, _, _ in throw URLError(.cannotConnectToHost) },
      log: { line in lines.update { $0.append(line) } })
    do {
      _ = try await processor.poll(state: &state, pairings: [phone], now: start)
      Issue.record("Expected the transport failure to trigger a retry")
    } catch {}
    #expect(state.ledger.isEmpty)
    #expect(lines.get().count == 1)
    #expect(lines.get()[0].contains("kind=mail pairing=Phone environment=sandbox status=none reason=none apns-id=none"))
    #expect(!lines.get()[0].contains(phone.token))
    #expect(!lines.get()[0].contains("cannotConnectToHost"))
    let retrySends = LockedBox(0)
    let retry = OfferWatchProcessor(
      listIDs: { _, _ in ["mail-transport"] }, fetchMessage: { _ in mail },
      send: { _, _, _ in retrySends.update { $0 += 1 }; return APNsDelivery(statusCode: 200) })
    _ = try await retry.poll(state: &state, pairings: [phone], now: start.addingTimeInterval(120))
    #expect(retrySends.get() == 1)
    #expect(state.ledger.last?.outcome == .sent)
  }

  @Test("A throw after one device accepts records delivery and prevents a duplicate")
  func partialAcceptedThenThrowIsNotRetried() async throws {
    var state = OfferWatchState(now: start)
    state.senders["offers@example.com"] = start
    let mail = WatchedMail(
      id: "mail-partial-throw", from: "offers@example.com", subject: "Offer",
      authenticationResults: "mx.google.com; dkim=pass header.d=example.com", internalDate: start)
    let tablet = OfferWatchPairing(id: "tablet", name: "Tablet", token: "tablet-token", environment: .production)
    let attempted = LockedBox<[String]>([])
    let processor = OfferWatchProcessor(
      listIDs: { _, _ in ["mail-partial-throw"] }, fetchMessage: { _ in mail },
      send: { _, pairing, _ in
        attempted.update { $0.append(pairing.id) }
        if pairing.id == "tablet" { throw URLError(.cannotConnectToHost) }
        return APNsDelivery(statusCode: 200)
      })
    do {
      _ = try await processor.poll(state: &state, pairings: [phone, tablet], now: start)
      Issue.record("Expected the second device send to fail")
    } catch {}
    #expect(state.ledger.last?.outcome == .sent)
    _ = try await processor.poll(state: &state, pairings: [phone, tablet], now: start.addingTimeInterval(120))
    #expect(attempted.get() == [phone.id, "tablet"])
  }

  @Test("Interrupted messages count toward the daily interrupting cap")
  func interruptedCountsTowardCap() async throws {
    var state = OfferWatchState(now: start)
    state.senders["offers@example.com"] = start
    state.ledger = (0..<OfferWatchState.dailyInterruptingCap).map {
      .init(messageID: "interrupted-\($0)", recordedAt: start, outcome: .interrupted)
    }
    let passive = LockedBox<Bool?>(nil)
    let processor = OfferWatchProcessor(
      listIDs: { _, _ in ["new-mail"] },
      fetchMessage: { id in WatchedMail(
        id: id, from: "offers@example.com", subject: "Offer",
        authenticationResults: "mx.google.com; dkim=pass header.d=example.com", internalDate: start)
      },
      send: { _, _, isPassive in passive.set(isPassive); return APNsDelivery(statusCode: 200) })
    _ = try await processor.poll(state: &state, pairings: [phone], now: start)
    #expect(passive.get() == true)
  }

  @Test("Heartbeat and status refusals log their kind, pairing, environment, and response")
  func statusRefusalLogging() async throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let lines = LockedBox<[String]>([])
    let delivery = APNsDelivery(statusCode: 400, reason: "BadPayload", apnsID: "request-3")
    let processor = OfferWatchProcessor(
      listIDs: { _, _ in [] }, fetchMessage: { _ in throw CancellationError() },
      send: { _, _, _ in delivery }, log: { line in lines.update { $0.append(line) } })
    var heartbeatState = OfferWatchState(now: start)
    let day = calendar.startOfDay(for: start).addingTimeInterval(8 * 60 * 60)
    try await processor.sendHeartbeat(state: &heartbeatState, pairings: [phone], now: day, calendar: calendar)
    #expect(lines.get().first?.contains("kind=heartbeat pairing=Phone environment=sandbox status=400") == true)

    let state = LockedBox(OfferWatchState(now: start))
    let dependencies = OfferWatchRuntimeDependencies(
      accessToken: { throw CancellationError() }, accountID: { _ in "account" },
      watchedAddresses: { WatchedAddressList(addresses: [], source: .local) },
      listIDs: { _, _, _ in [] }, fetchMessage: { _, _ in throw CancellationError() },
      send: { _, _, _ in delivery }, loadState: { state.get() }, saveState: { state.set($0) },
      loadPairings: { [phone] }, removePairings: { _ in }, now: { start },
      sleep: { _ in throw CancellationError() }, log: { line in lines.update { $0.append(line) } })
    await OfferWatchRunner(
      configuration: .init(hasClientPath: false, hasAPNsKey: true, hasAPNsIdentity: true),
      dependencies: dependencies).run()
    #expect(lines.get().contains { $0.contains("kind=status pairing=Phone environment=sandbox status=400") })
    #expect(lines.get().allSatisfy { $0.contains("reason=BadPayload apns-id=request-3") })
    #expect(lines.get().allSatisfy { !$0.contains(phone.token) })
  }

  @Test("The test command uses a passive status alert and returns accepted or refused responses")
  func testCommandSend() async throws {
    let accepted = try await OfferWatchTestCommand.send(pairName: "Phone", pairings: [phone]) { alert, pairing, passive in
      #expect(alert.title == "Offer Watch test")
      #expect(alert.body == "Offer Watch test")
      #expect(alert.sourceID == nil)
      #expect(pairing == phone)
      #expect(passive)
      return APNsDelivery(statusCode: 200, apnsID: "accepted-id")
    }
    #expect(accepted.accepted)

    let refused = try await OfferWatchTestCommand.send(pairName: "Phone", pairings: [phone]) { _, _, _ in
      APNsDelivery(statusCode: 403, reason: "InvalidProviderToken", apnsID: "refused-id")
    }
    #expect(!refused.accepted)
    #expect(refused.reason == "InvalidProviderToken")
  }

  @Test("Heartbeat starts after 08:00, counts the prior 24 hours and sends once per day")
  func heartbeat() async throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let day = calendar.startOfDay(for: start)
    let beforeEight = calendar.date(byAdding: .minute, value: 2, to: day)!
    var state = OfferWatchState(now: start)
    let sent = LockedBox<[OfferWatchAlert]>([])
    let processor = OfferWatchProcessor(
      listIDs: { _, _ in [] }, fetchMessage: { _ in throw CancellationError() },
      send: { alert, _, _ in sent.update { $0.append(alert) }; return APNsDelivery(statusCode: 200) })
    try await processor.sendHeartbeat(state: &state, pairings: [phone], now: beforeEight, calendar: calendar)
    #expect(sent.get().isEmpty)
    let eight = calendar.date(byAdding: .minute, value: 2, to: day.addingTimeInterval(8 * 3600))!
    state.ledger = [
      .init(messageID: "a", recordedAt: eight.addingTimeInterval(-60), outcome: .sent),
      .init(messageID: "b", recordedAt: eight.addingTimeInterval(-60), outcome: .rejectedAuthentication),
      .init(messageID: "c", recordedAt: eight.addingTimeInterval(-60), outcome: .interrupted),
      .init(messageID: "old", recordedAt: eight.addingTimeInterval(-25 * 3600), outcome: .sent),
    ]
    try await processor.sendHeartbeat(state: &state, pairings: [phone], now: eight, calendar: calendar)
    #expect(sent.get().count == 1)
    #expect(sent.get()[0].body.contains("3 screened, 1 alerts, 1 interrupted"))
    try await processor.sendHeartbeat(state: &state, pairings: [phone], now: eight.addingTimeInterval(60), calendar: calendar)
    #expect(sent.get().count == 1)
  }

  @Test("Heartbeat state is saved before send and restored when no device accepts")
  func heartbeatPersistenceOrderAndRollback() async throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let day = calendar.startOfDay(for: start).addingTimeInterval(9 * 60 * 60)
    let stateBox = LockedBox(OfferWatchState(now: start))
    let events = LockedBox<[String]>([])
    let processor = OfferWatchProcessor(
      listIDs: { _, _ in [] }, fetchMessage: { _ in throw CancellationError() },
      send: { _, _, _ in
        #expect(stateBox.get().lastHeartbeatAt == day)
        events.update { $0.append("send") }
        return APNsDelivery(statusCode: 400)
      })
    var state = stateBox.get()
    try await processor.sendHeartbeat(state: &state, pairings: [phone], now: day, calendar: calendar) { saved in
      stateBox.set(saved)
      events.update { $0.append("save-\(saved.lastHeartbeatAt == day ? "set" : "restored")") }
    }
    #expect(events.get() == ["save-set", "send", "save-restored"])
    #expect(state.lastHeartbeatAt == nil)
  }

  @Test("A heartbeat timestamp saved by a prior run suppresses that day's retry")
  func heartbeatSaveSurvivesRestart() async throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let day = calendar.startOfDay(for: start).addingTimeInterval(9 * 60 * 60)
    var state = OfferWatchState(now: start)
    state.lastHeartbeatAt = day
    let sends = LockedBox(0)
    let processor = OfferWatchProcessor(
      listIDs: { _, _ in [] }, fetchMessage: { _ in throw CancellationError() },
      send: { _, _, _ in sends.update { $0 += 1 }; return APNsDelivery(statusCode: 200) })
    try await processor.sendHeartbeat(state: &state, pairings: [phone], now: day, calendar: calendar)
    #expect(sends.get() == 0)
  }

  @Test("JWT has APNs claims and a verifiable ES256 signature")
  func jwtClaimsAndSignature() throws {
    let key = P256.Signing.PrivateKey()
    let now = start
    let token = try APNsAlertSender.jwt(keyID: "KEY123", teamID: "TEAM123", pem: key.pemRepresentation, now: now)
    let parts = token.split(separator: ".")
    #expect(parts.count == 3)
    func decode(_ part: Substring) throws -> Data {
      let value = String(part).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
      return try #require(Data(base64Encoded: value + String(repeating: "=", count: (4 - value.count % 4) % 4)))
    }
    let header = try #require(JSONSerialization.jsonObject(with: decode(parts[0])) as? [String: String])
    let claims = try #require(JSONSerialization.jsonObject(with: decode(parts[1])) as? [String: Any])
    #expect(header["alg"] == "ES256")
    #expect(header["kid"] == "KEY123")
    #expect(claims["iss"] as? String == "TEAM123")
    #expect(claims["iat"] as? Int == Int(now.timeIntervalSince1970))
    let signature = try P256.Signing.ECDSASignature(rawRepresentation: decode(parts[2]))
    let publicKey = try P256.Signing.PublicKey(x963Representation: key.publicKey.x963Representation)
    #expect(publicKey.isValidSignature(signature, for: Data("\(parts[0]).\(parts[1])".utf8)))
  }

  @Test("Refresh-only OAuth reports missing authorization without opening a listener")
  func refreshOnlyWithoutCredential() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let clientFile = directory.appending(path: "client.json")
    let clientID = "offer-watch-test-\(UUID().uuidString)"
    let client = """
    {"installed":{"client_id":"\(clientID)","client_secret":"secret","auth_uri":"https://example.test/auth","token_uri":"https://example.test/token"}}
    """
    try Data(client.utf8).write(to: clientFile)
    do {
      _ = try await GmailDesktopAuthorization.refreshOnly(clientFile: clientFile, scope: "mail")
      Issue.record("Expected missing stored refresh-token error")
    } catch let error as GmailDesktopAuthorizationError {
      if case .notAuthorized = error {} else { Issue.record("Expected notAuthorized, got \(error)") }
    } catch {
      Issue.record("Expected notAuthorized, got \(error)")
    }
  }

  @Test("Gmail access tokens are reused until five minutes before expiry")
  func accessTokenReuse() async throws {
    let now = LockedBox(start)
    let calls = LockedBox(0)
    let provider = GmailAccessTokenProvider(refresh: {
      calls.update { $0 += 1 }
      return GmailAccessToken(value: "token-\(calls.get())", expiresAt: now.get().addingTimeInterval(3600))
    }, now: { now.get() })
    #expect(try await provider.token() == "token-1")
    now.set(start.addingTimeInterval(10 * 60))
    #expect(try await provider.token() == "token-1")
    now.set(start.addingTimeInterval(56 * 60))
    #expect(try await provider.token() == "token-2")
    #expect(calls.get() == 2)
  }

  @Test("Notification tap is stored before the view exists and invalid IDs are rejected")
  @MainActor
  func coldTapState() {
    let model = OfferAlertsModel(environment: "sandbox")
    model.notificationTapped(messageID: "a1b2")
    #expect(model.pendingMessageID == "a1b2")
    #expect(model.messageResolution == .resolving)
    model.notificationTapped(messageID: "bad/id")
    #expect(model.pendingMessageID == "a1b2")
    #expect(!OfferAlertsModel.isValidMessageID("../secret"))
  }

  @Test("Message resolution checks local data first, then syncs on initial and retry attempts")
  @MainActor
  func messageResolution() async {
    let id = UUID()
    let found = LockedBox(false)
    let syncCount = LockedBox(0)
    let model = OfferAlertsModel(environment: "sandbox", lookupContentPiece: { _ in found.get() ? id : nil })
    await model.resolveMessage(messageID: "abcdef", syncMail: { syncCount.update { $0 += 1 } }, retrySync: true)
    #expect(model.messageResolution == .absent)
    #expect(syncCount.get() == 1)
    found.set(false)
    await model.resolveMessage(messageID: "abcdef", syncMail: {
      syncCount.update { $0 += 1 }
      found.set(true)
    }, retrySync: true)
    #expect(model.messageResolution == .found(id))
    await model.resolveMessage(messageID: "abcdef", syncMail: { syncCount.update { $0 += 1 } }, retrySync: false)
    #expect(model.messageResolution == .found(id))
    #expect(syncCount.get() == 2)
  }

  @Test("Authorized notification settings restore the device token and register without prompting")
  @MainActor
  func restoresRegistration() async {
    let model = OfferAlertsModel(environment: "sandbox")
    let registrationCalls = LockedBox(0)
    await model.authorizationDidChange(
      authorized: true, loadPersistedToken: { "saved-token" },
      registerForRemoteNotifications: { registrationCalls.update { $0 += 1 } })
    #expect(model.registration == .enabled)
    #expect(model.deviceToken == "saved-token")
    #expect(registrationCalls.get() == 1)
    await model.authorizationDidChange(
      authorized: false, loadPersistedToken: { Issue.record("Must not read token"); return nil },
      registerForRemoteNotifications: { registrationCalls.update { $0 += 1 } })
    #expect(registrationCalls.get() == 1)
  }

  @Test("Pairings live in their own file and removal rereads concurrent additions")
  func pairingStoreIsIndependent() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: directory) }
    let watcher = OfferWatchStore(directory: directory)
    let command = OfferWatchStore(directory: directory)
    let old = OfferWatchPairing(id: "old", name: "Old", token: "old-token", environment: .sandbox)
    let added = OfferWatchPairing(id: "new", name: "New", token: "new-token", environment: .production)
    try watcher.savePairings([old])
    try watcher.save(OfferWatchState(now: start))
    try command.savePairings([old, added])
    try watcher.removePairings(ids: ["old"])
    #expect(try watcher.loadPairings() == [added])
  }

  @Test("An unreadable iCloud watched list returns the labeled last-good copy")
  func watchedListFallback() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: directory) }
    let local = directory.appending(path: "support", directoryHint: .isDirectory)
    let cloud = directory.appending(path: "cloud", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: cloud.appending(path: "watched.txt", directoryHint: .isDirectory), withIntermediateDirectories: true)
    try Data("offers@example.com\n".utf8).write(to: local.appending(path: "watched.txt"))
    let list = try OfferWatchStore(directory: local, cloudFolder: cloud).watchedAddresses()
    #expect(list.addresses == ["offers@example.com"])
    #expect(list.source == .lastGoodCopy)
  }

  @Test("The default watched list folder is under the shared jon-platform container")
  func defaultWatchedListFolderUsesSharedContainer() {
    let home = FileManager.default.homeDirectoryForCurrentUser
    let store = OfferWatchStore(directory: home.appending(path: "support"))
    let expected = home.appending(
      path: "Library/Mobile Documents/iCloud~com~jonphillips~platform/Documents/Offer Watch",
      directoryHint: .isDirectory
    )

    #expect(store.cloudFolder == expected)
  }

  @Test("Terminal status is sent once per kind per local day")
  func statusRateLimit() async {
    let state = LockedBox(OfferWatchState(now: start))
    let sent = LockedBox<[OfferWatchAlert]>([])
    let events = LockedBox<[String]>([])
    let dependencies = OfferWatchRuntimeDependencies(
      accessToken: { throw CancellationError() }, accountID: { _ in "account" },
      watchedAddresses: { WatchedAddressList(addresses: [], source: .local) },
      listIDs: { _, _, _ in [] }, fetchMessage: { _, _ in throw CancellationError() },
      send: { alert, _, _ in
        #expect(state.get().lastStatusAt[OfferWatchStatusKind.missingConfiguration.rawValue] == start)
        events.update { $0.append("send") }
        sent.update { $0.append(alert) }
        return APNsDelivery(statusCode: 200)
      },
      loadState: { state.get() }, saveState: { saved in
        state.set(saved)
        events.update { $0.append("save") }
      }, loadPairings: { [phone] },
      removePairings: { _ in }, now: { start }, sleep: { _ in throw CancellationError() })
    let runner = OfferWatchRunner(
      configuration: .init(hasClientPath: false, hasAPNsKey: true, hasAPNsIdentity: true),
      dependencies: dependencies)
    await runner.run()
    await runner.run()
    #expect(sent.get().count == 1)
    #expect(sent.get().first?.collapseID == "offer-watch-status-missingConfiguration")
    #expect(state.get().lastStatusAt[OfferWatchStatusKind.missingConfiguration.rawValue] == start)
    #expect(Array(events.get().prefix(3)) == ["save", "send", "save"])
  }

  @Test("offerwatch report includes interrupted message sender and subject")
  func reportListsInterruptedMessages() throws {
    let directory = FileManager.default.temporaryDirectory
      .appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = OfferWatchStore(directory: directory)
    var state = OfferWatchState(now: start)
    state.ledger = [.init(
      messageID: "interrupted-report-id", recordedAt: start, outcome: .interrupted,
      sender: "Club <offers@example.com>", subject: "Maybe delivered offer")]
    try store.save(state)

    try OfferWatchReport.write(args: ["--days", "14"], store: store)
    let report = try String(contentsOf: directory.appending(path: "report.md"), encoding: .utf8)
    #expect(report.contains("## Interrupted messages"))
    #expect(report.contains("Club <offers@example.com>"))
    #expect(report.contains("Maybe delivered offer"))
    #expect(report.contains("interrupted-report-id"))
  }

  @Test(
    "A missing or revoked Gmail grant sends its own typed status and stops the runner",
    arguments: [
      (GmailDesktopAuthorizationError.notAuthorized, OfferWatchStatusKind.notAuthorized, "isn't authorized"),
      (GmailDesktopAuthorizationError.revokedGrant, OfferWatchStatusKind.revokedGrant, "Gmail access was revoked"),
    ])
  func grantStatus(error: GmailDesktopAuthorizationError, kind: OfferWatchStatusKind, text: String) async {
    let now = self.start
    let pairing = self.phone
    let state = LockedBox(OfferWatchState(now: now))
    let sent = LockedBox<[OfferWatchAlert]>([])
    let dependencies = OfferWatchRuntimeDependencies(
      accessToken: { throw error },
      accountID: { _ in "account" },
      watchedAddresses: { WatchedAddressList(addresses: [], source: .local) },
      listIDs: { _, _, _ in [] }, fetchMessage: { _, _ in throw CancellationError() },
      send: { alert, _, _ in sent.update { $0.append(alert) }; return APNsDelivery(statusCode: 200) },
      loadState: { state.get() }, saveState: { state.set($0) }, loadPairings: { [pairing] },
      removePairings: { _ in }, now: { now }, sleep: { _ in Issue.record("Terminal grant error must stop") })
    await OfferWatchRunner(
      configuration: .init(hasClientPath: true, hasAPNsKey: true, hasAPNsIdentity: true),
      dependencies: dependencies).run()
    #expect(sent.get().count == 1)
    #expect(sent.get()[0].body.contains(text))
    #expect(state.get().lastStatusAt[kind.rawValue] == now)
  }

  @Test("A changed Gmail account reports once and stops before reading the sender list")
  func accountChangeStopsRunner() async {
    let now = self.start
    let pairing = self.phone
    let previous = LockedBox(OfferWatchState(now: now))
    var accountState = previous.get()
    accountState.accountID = "old@example.com"
    previous.set(accountState)
    let senderReads = LockedBox(0)
    let sent = LockedBox<[OfferWatchAlert]>([])
    let dependencies = OfferWatchRuntimeDependencies(
      accessToken: { "token" }, accountID: { _ in "new@example.com" },
      watchedAddresses: { senderReads.update { $0 += 1 }; return WatchedAddressList(addresses: [], source: .local) },
      listIDs: { _, _, _ in [] }, fetchMessage: { _, _ in throw CancellationError() },
      send: { alert, _, _ in sent.update { $0.append(alert) }; return APNsDelivery(statusCode: 200) },
      loadState: { previous.get() }, saveState: { previous.set($0) }, loadPairings: { [pairing] },
      removePairings: { _ in }, now: { now }, sleep: { _ in Issue.record("Account change must stop") })
    await OfferWatchRunner(
      configuration: .init(hasClientPath: true, hasAPNsKey: true, hasAPNsIdentity: true),
      dependencies: dependencies).run()
    #expect(senderReads.get() == 0)
    #expect(sent.get().count == 1)
    #expect(sent.get()[0].body.contains("account changed"))
  }

  @Test("Transient errors back off without sending a generic status")
  func transientBackoff() async {
    let start = self.start
    let phone = self.phone
    let requestedSleep = LockedBox<Duration?>(nil)
    let sent = LockedBox<[OfferWatchAlert]>([])
    let dependencies = OfferWatchRuntimeDependencies(
      accessToken: { "token" }, accountID: { _ in "account" },
      watchedAddresses: { WatchedAddressList(addresses: ["offers@example.com"], source: .local) },
      listIDs: { _, _, _ in throw URLError(.timedOut) },
      fetchMessage: { _, _ in throw CancellationError() },
      send: { alert, _, _ in sent.update { $0.append(alert) }; return APNsDelivery(statusCode: 200) },
      loadState: { OfferWatchState(now: start) }, saveState: { _ in }, loadPairings: { [phone] },
      removePairings: { _ in }, now: { start }, sleep: { duration in
        requestedSleep.set(duration)
        throw CancellationError()
      })
    await OfferWatchRunner(
      configuration: .init(hasClientPath: true, hasAPNsKey: true, hasAPNsIdentity: true),
      dependencies: dependencies).run()
    #expect(requestedSleep.get() == .seconds(120))
    #expect(sent.get().isEmpty)
  }
}
