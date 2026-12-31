@testable import CockpitCore
import Foundation
import Synchronization
import Testing

@Suite
@MainActor
struct MorningPrepTests {
  @Test("Database write time separates writer wait, closure work, and return time")
  func writeMeasurement() {
    let measured = MorningPrepWriteMeasurement.measure(
      writeCalledAt: 1, closureStartedAt: 4, closureEndedAt: 6, awaitReturnedAt: 7)
    #expect(measured.waitSeconds == 3)
    #expect(measured.workSeconds == 2)
    #expect(measured.returnSeconds == 1)
  }

  @Test("A failed write is recorded separately and older write records still decode")
  func writeRollbackBreakdown() throws {
    var breakdown = MorningPrepWriteBreakdown()
    breakdown.recordRollback(.init(waitSeconds: 0.2, workSeconds: 1.1, returnSeconds: 0.4), messages: 10)
    #expect(breakdown.rolledBack == 1)
    #expect(breakdown.rolledBackMessages == 10)
    #expect(abs((breakdown.rolledBackSeconds ?? 0) - 1.7) < 0.0001)
    let priorJSON = #"{"commits":1,"writeWaitSeconds":0.1,"writeWorkSeconds":0.2,"writeReturnSeconds":0.3,"slowestWrite":null}"#
    let decoded = try JSONDecoder().decode(MorningPrepWriteBreakdown.self, from: Data(priorJSON.utf8))
    #expect(decoded.rolledBack == nil)
    #expect(decoded.rolledBackMessages == nil)
  }

  @Test("Slow SQL is captured only during a run, without bound arguments, and capped at ten")
  func slowStatementCapture() {
    let runID = UUID()
    MorningPrepStatementTrace.begin(runID)
    MorningPrepStatementTrace.record(sql: "SELECT ?", duration: 0.2)
    for index in 0..<12 {
      MorningPrepStatementTrace.record(sql: "SELECT \(index)", duration: 0.3 + Double(index) / 100)
    }
    // A run cut short after a stage still has what was captured so far.
    #expect(MorningPrepStatementTrace.current(runID).count == 10)
    #expect(MorningPrepStatementTrace.current(UUID()).isEmpty)
    let statements = MorningPrepStatementTrace.finish(runID)
    #expect(statements.count == 10)
    #expect(statements.first?.sql == "SELECT 11")
    MorningPrepStatementTrace.record(sql: "SELECT outside", duration: 1)
    #expect(MorningPrepStatementTrace.finish(runID).isEmpty)
  }

  @Test("Mail's 12-second share ends Mail while Feeds still has time in the 20-second run")
  func mailShareLeavesTimeForFeeds() async {
    let start = ContinuousClock().now
    let elapsed = Mutex(false)
    let feedCalls = Mutex(0)
    let client = MorningPrepClient(
      lastMailSync: { nil },
      syncMail: { elapsed.withLock { $0 = true }; throw CancellationError() },
      lastFeedPoll: { nil },
      pollFeeds: { _, _ in feedCalls.withLock { $0 += 1 }; return (1, 1) },
      processOffers: { _ in (0, 0) })
    let model = MorningPrep(client: client, store: .inMemory(), clock: .init(
      now: { elapsed.withLock { $0 } ? start.advanced(by: .seconds(13)) : start },
      sleep: { _ in try await CancellationSleep().sleep() }))

    let run = await model.run(.init(trigger: .automation, timeBudget: .seconds(20)))

    #expect(run.mail == .outOfTime)
    #expect(run.feeds == .completed(succeeded: 1, attempted: 1))
    #expect(feedCalls.withLock { $0 } == 1)
  }

  @Test("Mail without a run budget is not capped by the unattended share")
  func unbudgetedMailCanRunPastShare() async {
    let start = ContinuousClock().now
    let elapsed = Mutex(false)
    let syncCalls = Mutex(0)
    let client = MorningPrepClient(
      lastMailSync: { nil },
      syncMail: {
        syncCalls.withLock { $0 += 1 }
        elapsed.withLock { $0 = true }
        throw URLError(.timedOut)
      },
      lastFeedPoll: { nil }, pollFeeds: { _, _ in (0, 0) }, processOffers: { _ in (0, 0) })
    // Mail ends 13 s in. With a 12 s cap this would read as out of time; without a budget it's
    // Mail's own failure.
    let model = MorningPrep(client: client, store: .inMemory(), clock: .init(
      now: { elapsed.withLock { $0 } ? start.advanced(by: .seconds(13)) : start },
      sleep: { _ in try await CancellationSleep().sleep() }))

    let run = await model.run(.init(trigger: .manual))

    guard case .failed = run.mail else {
      Issue.record("Expected Mail's own failure, got \(String(describing: run.mail))")
      return
    }
    #expect(syncCalls.withLock { $0 } == 1)
  }

  @Test("Freshness is checked separately and manual refresh bypasses both checks")
  func independentFreshness() async {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let mailCalls = Mutex(0)
    let feedCalls = Mutex(0)
    let client = MorningPrepClient(
      lastMailSync: { now.addingTimeInterval(-2 * 60) },
      syncMail: { mailCalls.withLock { $0 += 1 }; return 3 },
      lastFeedPoll: { now.addingTimeInterval(-31 * 60) },
      pollFeeds: { _, _ in feedCalls.withLock { $0 += 1 }; return (2, 3) },
      processOffers: { _ in (0, 0) }
    )
    let model = MorningPrep(client: client, store: .inMemory(), now: { now })

    let opened = await model.run(.init(trigger: .open))
    #expect(opened.mail == .skippedFresh)
    #expect(opened.feeds == .completed(succeeded: 2, attempted: 3))
    #expect(mailCalls.withLock { $0 } == 0)
    #expect(feedCalls.withLock { $0 } == 1)

    let manual = await model.run(.init(trigger: .manual))
    #expect(manual.mail == .synced(3))
    #expect(manual.feeds == .completed(succeeded: 2, attempted: 3))
    #expect(mailCalls.withLock { $0 } == 1)
    #expect(feedCalls.withLock { $0 } == 2)
  }

  @Test("Mail progress is retained and older run records still decode")
  func mailBreakdownPersistence() async throws {
    var breakdown = GmailInboxProgress()
    breakdown.changesSeen = 12
    breakdown.fullReads = 3
    breakdown.labelsOnlyReads = 9
    breakdown.messagesWritten = 12
    breakdown.listingSeconds = 0.2
    breakdown.readingSeconds = 1.4
    breakdown.writingSeconds = 0.3
    let expectedBreakdown = breakdown
    let client = MorningPrepClient(
      lastMailSync: { nil }, syncMail: { 0 },
      syncMailWithProgress: { report in await report(expectedBreakdown); return 3 },
      lastFeedPoll: { nil }, pollFeeds: { _, _ in (0, 0) }, processOffers: { _ in (0, 0) })
    let store = MorningPrepRecordStore.inMemory()
    let model = MorningPrep(client: client, store: store)

    let run = await model.run(.init(trigger: .manualPrepare))
    #expect(run.mail == .synced(3))
    #expect(run.mailBreakdown == breakdown)

    let encoded = try JSONEncoder().encode(run)
    var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    object.removeValue(forKey: "mailBreakdown")
    let legacyData = try JSONSerialization.data(withJSONObject: object)
    let legacyRun = try JSONDecoder().decode(MorningPrepRun.self, from: legacyData)
    #expect(legacyRun.mailBreakdown == nil)
  }

  @Test("Feeds write breakdown is retained in its run record")
  func feedsBreakdownPersistence() async throws {
    var expected = MorningPrepWriteBreakdown()
    expected.record(.init(waitSeconds: 1.2, workSeconds: 0.3, returnSeconds: 0.1))
    expected.record(.init(waitSeconds: 0.4, workSeconds: 0.2, returnSeconds: 0.1))
    let expectedBreakdown = expected
    let client = MorningPrepClient(
      lastMailSync: { nil }, syncMail: { 0 }, lastFeedPoll: { nil },
      pollFeeds: { _, _ in (2, 2) },
      pollFeedsWithProgress: { _, _, progress in
        await progress(expectedBreakdown)
        return (2, 2)
      },
      processOffers: { _ in (0, 0) })
    let run = await MorningPrep(client: client, store: .inMemory()).run(.init(trigger: .manualPrepare))
    #expect(run.feedsBreakdown == expectedBreakdown)

    let encoded = try JSONEncoder().encode(run)
    var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    object.removeValue(forKey: "feedsBreakdown")
    let legacyRun = try JSONDecoder().decode(MorningPrepRun.self, from: JSONSerialization.data(withJSONObject: object))
    #expect(legacyRun.feedsBreakdown == nil)
  }

  @Test("A Mail stage stopped at its budget retains the latest breakdown")
  func outOfTimeMailKeepsBreakdown() async {
    let now = ContinuousClock().now
    let expired = Mutex(false)
    var breakdown = GmailInboxProgress()
    breakdown.changesSeen = 8
    breakdown.fullReads = 2
    breakdown.labelsOnlyReads = 6
    breakdown.messagesWritten = 5
    let expectedBreakdown = breakdown
    let client = MorningPrepClient(
      lastMailSync: { nil }, syncMail: { 0 },
      syncMailWithProgress: { report in
        await report(expectedBreakdown)
        expired.withLock { $0 = true }
        throw CancellationError()
      },
      lastFeedPoll: { nil }, pollFeeds: { _, _ in (0, 0) }, processOffers: { _ in (0, 0) })
    let model = MorningPrep(
      client: client, store: .inMemory(),
      clock: .init(
        now: { expired.withLock { $0 } ? now.advanced(by: .seconds(2)) : now },
        sleep: { _ in try await CancellationSleep().sleep() }))

    let run = await model.run(.init(trigger: .automation, timeBudget: .seconds(1)))

    #expect(run.mail == .outOfTime)
    #expect(run.mailBreakdown == expectedBreakdown)
  }

  @Test("Unattended refresh never applies policies and missing authorization does not stop feeds")
  func unattendedAuthorizationBoundary() async {
    let policyCalls = Mutex(0)
    let feedCalls = Mutex(0)
    let client = MorningPrepClient(
      lastMailSync: { nil },
      syncMail: { throw MorningPrepAuthorizationError.notAuthorized },
      applyPolicies: { policyCalls.withLock { $0 += 1 } },
      lastFeedPoll: { nil },
      pollFeeds: { _, _ in feedCalls.withLock { $0 += 1 }; return (1, 1) },
      processOffers: { _ in (0, 0) }
    )
    let model = MorningPrep(client: client, store: .inMemory(), clock: stillClock())
    let run = await model.run(.init(trigger: .automation))

    #expect(run.mail == .notAuthorized)
    #expect(run.feeds == .completed(succeeded: 1, attempted: 1))
    #expect(policyCalls.withLock { $0 } == 0)
    #expect(feedCalls.withLock { $0 } == 1)
  }

  @Test("A completed step is retained when the deadline passes before the next step")
  func budgetStopsRemainingSteps() async {
    let feedCalls = Mutex(0)
    let summaryCalls = Mutex(0)
    let didFinishMail = Mutex(false)
    let instant = ContinuousClock().now
    let client = MorningPrepClient(
      lastMailSync: { nil },
      syncMail: { didFinishMail.withLock { $0 = true }; return 1 },
      lastFeedPoll: { nil },
      pollFeeds: { _, _ in feedCalls.withLock { $0 += 1 }; return (0, 0) },
      processOffers: { _ in summaryCalls.withLock { $0 += 1 }; return (0, 0) }
    )
    let model = MorningPrep(
      client: client, store: .inMemory(),
      clock: .init(
        now: { didFinishMail.withLock { $0 } ? instant.advanced(by: .seconds(1)) : instant },
        sleep: { _ in try await CancellationSleep().sleep() }))
    let run = await model.run(.init(trigger: .automation, timeBudget: .milliseconds(10)))

    #expect(run.mail == .synced(1))
    #expect(run.feeds == .outOfTime)
    #expect(run.summaries == .outOfTime)
    #expect(feedCalls.withLock { $0 } == 0)
    #expect(summaryCalls.withLock { $0 } == 0)
  }

  @Test("An unattended join keeps its own budget and stores the unfinished stages")
  func unattendedJoinTimesOutAndRecordsRow() async {
    let gate = AsyncGate()
    let client = MorningPrepClient(
      lastMailSync: { nil }, syncMail: { await gate.pause(); return 1 },
      lastFeedPoll: { nil }, pollFeeds: { _, _ in (1, 1) }, processOffers: { _ in (1, 0) })
    let timeoutSleep = ManualSleep()
    let receivedDuration = Mutex<Duration?>(nil)
    let didTimeout = Mutex(false)
    let model = MorningPrep(client: client, store: .inMemory(), now: {
      Date(timeIntervalSince1970: 100 + (didTimeout.withLock { $0 } ? 0.02 : 0))
    }, clock: .init(
      now: { ContinuousClock().now }, sleep: { duration in
        receivedDuration.withLock { $0 = duration }
        try await timeoutSleep.sleep(duration)
        didTimeout.withLock { $0 = true }
      }))
    let original = Task { await model.run(.init(trigger: .manual)) }
    await gate.waitUntilEntered()

    let joining = Task { await model.run(.init(trigger: .automation, timeBudget: .milliseconds(20))) }
    await timeoutSleep.waitUntilEntered()
    await timeoutSleep.fire()
    let joined = await joining.value

    #expect(receivedDuration.withLock { $0 } == .milliseconds(20))
    #expect(joined.outcome == .joined)
    #expect(joined.mail == .outOfTime)
    #expect(joined.feeds == .outOfTime)
    #expect(joined.summaries == .outOfTime)
    #expect(joined.joinedRunID != nil)
    // The row starts when the request arrived, not when it stopped waiting.
    #expect(joined.endedAt == joined.startedAt.addingTimeInterval(0.02))
    #expect(model.records.filter { $0.outcome == .joined }.count == 1)
    #expect(model.todayStatus() == .running)
    await gate.release()
    _ = await original.value
  }

  @Test("An unattended join that finishes in budget saves a joined row")
  func unattendedJoinCompletesInBudget() async {
    let gate = AsyncGate()
    let client = MorningPrepClient(
      lastMailSync: { nil }, syncMail: { await gate.pause(); return 2 },
      lastFeedPoll: { nil }, pollFeeds: { _, _ in (3, 3) }, processOffers: { _ in (1, 0) })
    let sleep = CancellationSleep()
    let model = MorningPrep(client: client, store: .inMemory(), clock: stillClock(sleep: sleep))
    let original = Task { await model.run(.init(trigger: .manual)) }
    await gate.waitUntilEntered()
    let joining = Task { await model.run(.init(trigger: .automation, timeBudget: .seconds(1))) }
    await sleep.waitUntilEntered()
    await gate.release()

    let result = await joining.value
    _ = await original.value

    #expect(result.mail == .synced(2))
    #expect(model.records.filter { $0.outcome == .joined }.count == 1)
    #expect(model.records.first(where: { $0.outcome == .joined })?.mail == .synced(2))
  }

  @Test("Foreground arrivals start one open run, including a return from background")
  func foregroundOpenRunGate() async {
    let calls = Mutex(0)
    let client = MorningPrepClient(
      lastMailSync: { nil }, syncMail: { calls.withLock { $0 += 1 }; return 1 },
      lastFeedPoll: { nil }, pollFeeds: { _, _ in (1, 1) }, processOffers: { _ in (0, 0) })
    let model = MorningPrep(client: client, store: .inMemory())

    await model.foregroundDidChange(isActive: false)
    #expect(model.records.isEmpty)
    await model.foregroundDidChange(isActive: true)
    await model.foregroundDidChange(isActive: true)
    await model.foregroundDidChange(isActive: false)
    await model.foregroundDidChange(isActive: true)

    #expect(calls.withLock { $0 } == 2)
    #expect(model.records.filter { $0.trigger == .open }.count == 2)
  }

  @Test("Each executed stage stores its start and end")
  func stageTimesArePersisted() async {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let client = MorningPrepClient(
      lastMailSync: { nil }, syncMail: { 1 }, applyPolicies: {}, lastFeedPoll: { nil },
      pollFeeds: { _, _ in (1, 1) }, processOffers: { _ in (0, 0) })
    let model = MorningPrep(client: client, store: .inMemory(), now: { start })

    let run = await model.run(.init(trigger: .open))

    #expect(run.mailStartedAt == start)
    #expect(run.mailEndedAt == start)
    #expect(run.policiesStartedAt == start)
    #expect(run.policiesEndedAt == start)
    #expect(run.feedsStartedAt == start)
    #expect(run.feedsEndedAt == start)
    #expect(run.summariesStartedAt == start)
    #expect(run.summariesEndedAt == start)
  }

  @Test("Concurrent callers share one operation, and cancelling a waiter leaves it running")
  func singleFlightAndCancelledWaiter() async {
    let mailCalls = Mutex(0)
    let policyCalls = Mutex(0)
    let lastSync = Mutex<Date?>(nil)
    let gate = AsyncGate()
    let client = MorningPrepClient(
      lastMailSync: { lastSync.withLock { $0 } },
      syncMail: {
        mailCalls.withLock { $0 += 1 }
        await gate.pause()
        lastSync.withLock { $0 = Date() }
        return 1
      },
      applyPolicies: { policyCalls.withLock { $0 += 1 } },
      lastFeedPoll: { nil },
      pollFeeds: { _, _ in (1, 1) },
      processOffers: { _ in (0, 0) }
    )
    let model = MorningPrep(client: client, store: .inMemory(), clock: stillClock())
    let first = Task { await model.run(.init(trigger: .automation)) }
    await gate.waitUntilEntered()
    let waiter = Task { await model.run(.init(trigger: .open)) }
    let secondWaiter = Task { await model.run(.init(trigger: .open)) }
    waiter.cancel()
    await Task.yield()
    await gate.release()
    _ = await first.value
    _ = await waiter.value
    _ = await secondWaiter.value

    #expect(mailCalls.withLock { $0 } == 1)
    #expect(policyCalls.withLock { $0 } == 1)
  }

  @Test("A failed mail attempt does not make a later unattended run fresh")
  func failedMailIsRetried() async {
    let calls = Mutex(0)
    let client = MorningPrepClient(
      lastMailSync: { nil },
      syncMail: {
        let attempt = calls.withLock { value -> Int in value += 1; return value }
        if attempt == 1 { throw NSError(domain: "mail", code: 1, userInfo: [NSLocalizedDescriptionKey: "Offline"]) }
        return 4
      },
      lastFeedPoll: { nil }, pollFeeds: { _, _ in (1, 1) },
      processOffers: { _ in (0, 0) })
    // Unattended runs have a time budget. A clock that stands still keeps a slow test host from spending it.
    let instant = ContinuousClock().now
    let model = MorningPrep(client: client, store: .inMemory(), clock: stillClock(at: instant))

    let failed = await model.run(.init(trigger: .automation))
    let retried = await model.run(.init(trigger: .automation))

    #expect(failed.mail == .failed("Offline"))
    #expect(retried.mail == .synced(4))
    #expect(calls.withLock { $0 } == 2)
  }

  @Test("A successful recent summary pass is skipped on the next app open")
  func summariesHaveFreshness() async {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let summaryCalls = Mutex(0)
    let client = MorningPrepClient(
      lastMailSync: { now }, syncMail: { 0 }, lastFeedPoll: { now },
      pollFeeds: { _, _ in (0, 0) },
      processOffers: { _ in summaryCalls.withLock { $0 += 1 }; return (1, 0) })
    let model = MorningPrep(client: client, store: .inMemory(), now: { now })

    let first = await model.run(.init(trigger: .open))
    let second = await model.run(.init(trigger: .open))

    #expect(first.summaries == .completed(done: 1, waiting: 0))
    #expect(second.summaries == .skipped)
    #expect(summaryCalls.withLock { $0 } == 1)
  }

  @Test(
    "Manual refresh and the Prepare button run after an in-flight open skipped fresh data",
    arguments: [MorningPrepTrigger.manual, .manualPrepare])
  func manualRefreshFollowsOpen(trigger: MorningPrepTrigger) async {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let mailCalls = Mutex(0)
    let feedCalls = Mutex(0)
    let offerCalls = Mutex(0)
    let gate = AsyncGate()
    let client = MorningPrepClient(
      lastMailSync: { now.addingTimeInterval(-60) },
      syncMail: { mailCalls.withLock { $0 += 1 }; return 1 },
      lastFeedPoll: { now.addingTimeInterval(-60) },
      pollFeeds: { _, _ in feedCalls.withLock { $0 += 1 }; return (1, 1) },
      processOffers: { _ in
        let call = offerCalls.withLock { value -> Int in value += 1; return value }
        if call == 1 { await gate.pause() }
        return (1, 0)
      })
    let model = MorningPrep(client: client, store: .inMemory(), now: { now })
    let opening = Task { await model.run(.init(trigger: .open)) }
    await gate.waitUntilEntered()
    let manual = Task { await model.run(.init(trigger: trigger)) }
    await Task.yield()
    await gate.release()

    _ = await opening.value
    let result = await manual.value

    #expect(result.trigger == trigger)
    #expect(mailCalls.withLock { $0 } == 1)
    #expect(feedCalls.withLock { $0 } == 1)
    #expect(offerCalls.withLock { $0 } == 2)
  }

  @Test("A failed feed request counts as attempted for the ready rule")
  func attemptedFeedFailuresCanBeReady() async {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    let firstOpen = calendar.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: 7))!
    let store = MorningPrepRecordStore.inMemory()
    store.recordFirstOpen(at: firstOpen, calendar: calendar)
    var run = MorningPrepRun(trigger: .automation, startedAt: firstOpen.addingTimeInterval(-60))
    run.mail = .synced(1)
    run.feeds = .completed(succeeded: 0, attempted: 5)
    run.summaries = .completed(done: 0, waiting: 0)
    run.endedAt = firstOpen.addingTimeInterval(-30)
    run.state = .finished
    store.save(run, now: firstOpen)
    let client = MorningPrepClient(
      lastMailSync: { nil }, syncMail: { 0 }, lastFeedPoll: { nil },
      pollFeeds: { _, _ in (0, 0) }, processOffers: { _ in (0, 0) })
    let model = MorningPrep(client: client, store: store)

    #expect(model.readyRun(on: store.days[0])?.id == run.id)
  }

  @Test("Unfinished runs stay recorded as interrupted and first open is idempotent")
  func interruptedRunAndFirstOpen() {
    let store = MorningPrepRecordStore.inMemory()
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let run = MorningPrepRun(trigger: .automation, startedAt: start)
    store.save(run, now: start)
    let calendar = Calendar(identifier: .gregorian)
    let beforeFour = calendar.date(bySettingHour: 3, minute: 59, second: 0, of: start)!
    store.recordFirstOpen(at: beforeFour, calendar: calendar)
    #expect(store.days.isEmpty)
    let afterFour = calendar.date(bySettingHour: 4, minute: 0, second: 0, of: start)!
    store.recordFirstOpen(at: afterFour, calendar: calendar)
    store.recordFirstOpen(at: afterFour.addingTimeInterval(60), calendar: calendar)
    #expect(store.days.count == 1)
    #expect(store.records.first?.state == .running)

    let client = MorningPrepClient(
      lastMailSync: { nil }, syncMail: { 0 }, lastFeedPoll: { nil },
      pollFeeds: { _, _ in (0, 0) }, processOffers: { _ in (0, 0) })
    let model = MorningPrep(client: client, store: store, now: { start })
    #expect(model.records.first?.state == .interrupted)
  }

  @Test("Ready requires a completed unattended run after four and before first open")
  func readyRule() async {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    let day = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 7))!
    let beforeOpen = day.addingTimeInterval(-20 * 60)
    let store = MorningPrepRecordStore.inMemory()
    store.recordFirstOpen(at: day, calendar: calendar)
    let client = MorningPrepClient(
      lastMailSync: { nil }, syncMail: { 2 }, lastFeedPoll: { nil },
      pollFeeds: { _, _ in (3, 3) }, processOffers: { _ in (0, 0) })
    let model = MorningPrep(client: client, store: store, now: { beforeOpen }, clock: stillClock())
    let result = await model.run(.init(trigger: .automation))
    #expect(result.endedAt != nil)
    #expect(result.state == .finished)
    #expect(result.mail == .synced(2))
    #expect(result.feeds == .completed(succeeded: 3, attempted: 3))
    #expect(result.endedAt! < store.days[0].firstOpenAt)
    #expect(model.readyRun(on: store.days[0]) != nil)
  }

  @Test("The next refresh follows the 5:30 and daytime schedule across local-time edges")
  func nextRefreshDate() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    let earlyMorning = calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 3))!
    let fiveAM = calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 5))!
    let fiveThirtyAM = calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 5, minute: 30))!
    let sixAM = calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 6))!
    let oneFifteenPM = calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 13, minute: 15))!
    let eightPM = calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 20))!
    let eightOhOnePM = calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 20, minute: 0, second: 1))!
    let eightThirtyPM = calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 20, minute: 30))!
    let tenPM = calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 22))!
    let beforeFallBackDay = calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 5, minute: 31))!
    let lateEvening = calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 23, minute: 50))!
    let fallBackNextMorning = calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 5, minute: 30))!
    let beforeBoundary = calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 5, minute: 29))!
    let afterBoundary = calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 5, minute: 31))!
    let nextDay = calendar.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 5, minute: 30))!
    var daylightSavingComponents = DateComponents(year: 2026, month: 11, day: 1, hour: 1, minute: 30)
    daylightSavingComponents.timeZone = calendar.timeZone
    let fallBackOneThirty = calendar.nextDate(
      after: calendar.date(from: DateComponents(year: 2026, month: 11, day: 1))!.addingTimeInterval(-1),
      matching: daylightSavingComponents, matchingPolicy: .nextTime, repeatedTimePolicy: .first, direction: .forward
    )!
    let acrossFallBack = fallBackOneThirty.addingTimeInterval(MorningPrepSchedule.daytimeRefreshInterval)

    #expect(MorningPrepSchedule.nextRefresh(after: earlyMorning, calendar: calendar) ==
      calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 5, minute: 30)))
    #expect(MorningPrepSchedule.nextRefresh(after: fiveAM, calendar: calendar) ==
      calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 5, minute: 30)))
    #expect(MorningPrepSchedule.nextRefresh(after: fiveThirtyAM, calendar: calendar) ==
      calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 7, minute: 30)))
    #expect(MorningPrepSchedule.nextRefresh(after: sixAM, calendar: calendar) ==
      calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 8)))
    #expect(MorningPrepSchedule.nextRefresh(after: oneFifteenPM, calendar: calendar) ==
      calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 15, minute: 15)))
    #expect(MorningPrepSchedule.nextRefresh(after: eightPM, calendar: calendar) == tenPM)
    #expect(MorningPrepSchedule.nextRefresh(after: eightOhOnePM, calendar: calendar) == fallBackNextMorning)
    #expect(MorningPrepSchedule.nextRefresh(after: eightThirtyPM, calendar: calendar) == fallBackNextMorning)
    #expect(MorningPrepSchedule.nextRefresh(after: beforeFallBackDay, calendar: calendar) ==
      calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 7, minute: 31)))
    #expect(MorningPrepSchedule.nextRefresh(after: lateEvening, calendar: calendar) == fallBackNextMorning)
    #expect(MorningPrepSchedule.nextRefresh(after: beforeBoundary, calendar: calendar) ==
      calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 5, minute: 30)))
    #expect(MorningPrepSchedule.nextRefresh(after: afterBoundary, calendar: calendar) ==
      calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 7, minute: 31)))
    #expect(calendar.component(.hour, from: acrossFallBack) == 2)
    #expect(calendar.timeZone.secondsFromGMT(for: acrossFallBack) !=
      calendar.timeZone.secondsFromGMT(for: fallBackOneThirty))
    #expect(MorningPrepSchedule.nextRefresh(after: fallBackOneThirty, calendar: calendar) ==
      calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 5, minute: 30)))
    #expect(MorningPrepSchedule.nextRefresh(after: nextDay, calendar: calendar) ==
      calendar.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 7, minute: 30)))
  }

  @Test("A background run reschedules first and reports a refused request")
  func backgroundScheduleFailure() async {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let testCalendar = calendar
    let scheduledDate = Mutex<Date?>(nil)
    let client = MorningPrepClient(
      lastMailSync: { nil }, syncMail: { throw NSError(domain: "mail", code: 1) },
      lastFeedPoll: { nil }, pollFeeds: { _, _ in (0, 0) }, processOffers: { _ in (0, 0) })
    let scheduler = MorningPrepSchedulerClient { date in
      scheduledDate.withLock { $0 = date }
      throw NSError(domain: "scheduler", code: 1, userInfo: [NSLocalizedDescriptionKey: "Background App Refresh is unavailable"])
    }
    let scheduleStore = MorningPrepScheduleStore.inMemory()
    let model = MorningPrep(
      client: client, scheduler: scheduler, scheduleStore: scheduleStore, store: .inMemory(),
      now: { now }, calendar: { testCalendar })

    _ = await model.run(.init(trigger: .backgroundRefresh))

    #expect(scheduledDate.withLock { $0 } == MorningPrepSchedule.nextRefresh(after: now, calendar: testCalendar))
    #expect(model.scheduleFailure == "Background App Refresh is unavailable")
    let reopened = MorningPrep(client: client, scheduleStore: scheduleStore, store: .inMemory(), now: { now })
    #expect(reopened.scheduleFailure == "Background App Refresh is unavailable")
  }

  @Test("A background refresh that finds the first download unfinished still schedules the next one")
  func waitingBackgroundRefreshSchedulesNext() async {
    let scheduled = Mutex(0)
    let model = MorningPrep(
      client: MorningPrepClient(
        isWaitingForDownload: { true }, lastMailSync: { nil }, syncMail: { 0 }, lastFeedPoll: { nil },
        pollFeeds: { _, _ in (0, 0) }, processOffers: { _ in (0, 0) }),
      scheduler: MorningPrepSchedulerClient { _ in scheduled.withLock { $0 += 1 } },
      scheduleStore: .inMemory(), store: .inMemory())

    let run = await model.run(.init(trigger: .backgroundRefresh))

    #expect(run.mail == .failed("Waiting for the first iCloud download."))
    #expect(scheduled.withLock { $0 } == 1)
  }

  @Test("A background refresh stops when today's unattended run is already ready")
  func alreadyReadyBackgroundRefresh() async throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    let testCalendar = calendar
    let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: 6, minute: 30))!
    let store = MorningPrepRecordStore.inMemory()
    var ready = MorningPrepRun(trigger: .automation, startedAt: now.addingTimeInterval(-600))
    ready.mail = .synced(2)
    ready.feeds = .completed(succeeded: 0, attempted: 4)
    ready.summaries = .completed(done: 0, waiting: 0)
    ready.endedAt = now.addingTimeInterval(-540)
    ready.state = .finished
    store.save(ready, now: now)
    store.recordFirstOpen(at: now, calendar: testCalendar)
    let workCalls = Mutex(0)
    let client = MorningPrepClient(
      lastMailSync: { nil }, syncMail: { workCalls.withLock { $0 += 1 }; return 0 },
      lastFeedPoll: { nil },
      pollFeeds: { _, _ in workCalls.withLock { $0 += 1 }; return (1, 1) },
      processOffers: { _ in workCalls.withLock { $0 += 1 }; return (0, 0) })
    let model = MorningPrep(client: client, store: store, now: { now }, calendar: { testCalendar })

    let result = await model.run(.init(trigger: .backgroundRefresh))

    #expect(result.trigger == .backgroundRefresh)
    #expect(result.outcome == .alreadyReady)
    #expect(result.state == .finished)
    #expect(result.endedAt == now)
    #expect(model.records.count == 2)
    #expect(workCalls.withLock { $0 } == 0)
    #expect(model.readyRun(on: model.days[0])?.id == ready.id)
    #expect(model.todayStatus(at: now) == .ready(ready.endedAt!))

    let encodedMarker = try #require(try? JSONEncoder().encode(result))
    var oldRecord = try #require(try? JSONSerialization.jsonObject(with: encodedMarker) as? [String: Any])
    ["outcome", "joinedRunID", "mailStartedAt", "mailEndedAt", "policiesStartedAt", "policiesEndedAt",
      "feedsStartedAt", "feedsEndedAt", "summariesStartedAt", "summariesEndedAt"].forEach {
      oldRecord.removeValue(forKey: $0)
    }
    let oldData = try #require(try? JSONSerialization.data(withJSONObject: oldRecord))
    let decoded = try #require(try? JSONDecoder().decode(MorningPrepRun.self, from: oldData))
    #expect(decoded.outcome == nil)
  }

  @Test("A daytime background refresh runs and skips data that is still fresh")
  func daytimeBackgroundRefreshWithFreshData() async {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    let testCalendar = calendar
    let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: 9))!
    let store = MorningPrepRecordStore.inMemory()
    var ready = storedRun(
      trigger: .automation, startedAt: now.addingTimeInterval(-3 * 60 * 60),
      endedAt: now.addingTimeInterval(-3 * 60 * 60 + 60), mail: .synced(2),
      feeds: .completed(succeeded: 4, attempted: 4))
    ready.summaries = .completed(done: 0, waiting: 0)
    store.save(ready, now: now)
    let client = MorningPrepClient(
      lastMailSync: { now.addingTimeInterval(-60) },
      syncMail: { 0 },
      lastFeedPoll: { now.addingTimeInterval(-60) },
      pollFeeds: { _, _ in (4, 4) }, processOffers: { _ in (0, 0) })
    let model = MorningPrep(client: client, store: store, now: { now }, calendar: { testCalendar })

    let result = await model.run(.init(trigger: .backgroundRefresh))

    #expect(result.outcome == nil)
    #expect(result.mail == .skippedFresh)
    #expect(result.feeds == .skippedFresh)
  }

  @Test("Today status derives every state from today's run records")
  func todayStatusDerivation() async {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let testCalendar = calendar
    let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: 7))!
    let updateEnd = now.addingTimeInterval(4 * 60)
    let emptyClient = MorningPrepClient(
      lastMailSync: { nil }, syncMail: { 2 }, lastFeedPoll: { nil },
      pollFeeds: { _, _ in (7, 9) }, processOffers: { _ in (0, 0) })

    let emptyStore = MorningPrepRecordStore.inMemory()
    let oldRun = storedRun(
      trigger: .open, startedAt: now.addingTimeInterval(-24 * 60 * 60),
      endedAt: now.addingTimeInterval(-24 * 60 * 60 + 60), mail: .synced(1),
      feeds: .completed(succeeded: 1, attempted: 1))
    emptyStore.save(oldRun, now: now)
    let noRunToday = MorningPrep(client: emptyClient, store: emptyStore, now: { now }, calendar: { testCalendar })
    #expect(noRunToday.todayStatus(at: now) == nil)

    let readyStore = MorningPrepRecordStore.inMemory()
    readyStore.recordFirstOpen(at: now, calendar: testCalendar)
    let ready = storedRun(
      trigger: .automation, startedAt: now.addingTimeInterval(-10 * 60),
      endedAt: now.addingTimeInterval(-8 * 60), mail: .synced(2),
      feeds: .completed(succeeded: 7, attempted: 9))
    readyStore.save(ready, now: now)
    let readyModel = MorningPrep(client: emptyClient, store: readyStore, now: { now }, calendar: { testCalendar })
    #expect(readyModel.todayStatus(at: now) == .ready(ready.endedAt!))

    let updatedStore = MorningPrepRecordStore.inMemory()
    updatedStore.recordFirstOpen(at: now, calendar: testCalendar)
    updatedStore.save(storedRun(
      trigger: .open, startedAt: now, endedAt: updateEnd, mail: .synced(2),
      feeds: .completed(succeeded: 9, attempted: 9)), now: updateEnd)
    let updatedModel = MorningPrep(client: emptyClient, store: updatedStore, now: { updateEnd }, calendar: { testCalendar })
    #expect(updatedModel.todayStatus(at: now) == .updated(updateEnd))

    let interruptedStore = MorningPrepRecordStore.inMemory()
    interruptedStore.save(storedRun(
      trigger: .backgroundRefresh, startedAt: now, endedAt: nil, mail: nil, feeds: nil,
      state: .interrupted), now: now)
    let interruptedModel = MorningPrep(client: emptyClient, store: interruptedStore, now: { now }, calendar: { testCalendar })
    #expect(interruptedModel.todayStatus(at: now) == .problem("Update didn't finish"))

    let unauthorizedStore = MorningPrepRecordStore.inMemory()
    unauthorizedStore.save(storedRun(
      trigger: .open, startedAt: now, endedAt: updateEnd, mail: .notAuthorized,
      feeds: .completed(succeeded: 9, attempted: 9)), now: updateEnd)
    let unauthorizedModel = MorningPrep(client: emptyClient, store: unauthorizedStore, now: { updateEnd }, calendar: { testCalendar })
    #expect(unauthorizedModel.todayStatus(at: now) == .problem("Mail not updated: sign in to Gmail"))

    let failedFeedsStore = MorningPrepRecordStore.inMemory()
    failedFeedsStore.save(storedRun(
      trigger: .open, startedAt: now, endedAt: updateEnd, mail: .synced(2),
      feeds: .completed(succeeded: 7, attempted: 9)), now: updateEnd)
    let failedFeedsModel = MorningPrep(client: emptyClient, store: failedFeedsStore, now: { updateEnd }, calendar: { testCalendar })
    #expect(failedFeedsModel.todayStatus(at: now) == .problem("2 of 9 feeds didn't load"))

    let gate = AsyncGate()
    let runningClient = MorningPrepClient(
      lastMailSync: { nil }, syncMail: { 2 }, lastFeedPoll: { nil },
      pollFeeds: { _, _ in (9, 9) }, processOffers: { _ in await gate.pause(); return (0, 0) })
    let runningModel = MorningPrep(client: runningClient, store: .inMemory(), now: { now }, calendar: { testCalendar })
    let runningTask = Task { await runningModel.run(.init(trigger: .open)) }
    await gate.waitUntilEntered()
    #expect(runningModel.todayStatus(at: now) == .running)
    await gate.release()
    _ = await runningTask.value
  }

  @Test("An already-ready marker never sets Today's line")
  func alreadyReadyMarkerDoesNotSetTodayLine() async {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    let testCalendar = calendar
    let firstOpen = calendar.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: 6))!
    let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: 6, minute: 59))!
    let store = MorningPrepRecordStore.inMemory()
    store.recordFirstOpen(at: firstOpen, calendar: testCalendar)
    // The automation finished after first open, so it can't make the day ready, but it stops a later background run.
    let automationEnd = calendar.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: 6, minute: 52))!
    store.save(MorningPrepRun(
      trigger: .automation, startedAt: automationEnd.addingTimeInterval(-60), endedAt: automationEnd,
      state: .finished, mail: .synced(1), feeds: .completed(succeeded: 3, attempted: 3),
      summaries: .completed(done: 0, waiting: 0)), now: automationEnd)
    let client = MorningPrepClient(
      lastMailSync: { nil }, syncMail: { 0 }, lastFeedPoll: { nil },
      pollFeeds: { _, _ in (0, 0) }, processOffers: { _ in (0, 0) })
    let model = MorningPrep(client: client, store: store, now: { now }, calendar: { testCalendar })

    let marker = await model.run(.init(trigger: .backgroundRefresh))

    #expect(marker.outcome == .alreadyReady)
    #expect(model.todayStatus(at: now) == .updated(automationEnd))
  }

  @Test("A later working run replaces the ready line; the first open's run and an already-ready marker do not")
  func laterRunReplacesReadyTodayStatus() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let testCalendar = calendar
    let firstOpen = calendar.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: 7))!
    let readyEnd = firstOpen.addingTimeInterval(-60)
    let laterEnd = firstOpen.addingTimeInterval(4 * 60)
    let ready = storedRun(
      trigger: .automation, startedAt: firstOpen.addingTimeInterval(-10 * 60), endedAt: readyEnd,
      mail: .synced(2), feeds: .completed(succeeded: 9, attempted: 9))
    let store = MorningPrepRecordStore.inMemory()
    store.recordFirstOpen(at: firstOpen, calendar: testCalendar)
    store.save(ready, now: firstOpen)
    let client = MorningPrepClient(
      lastMailSync: { nil }, syncMail: { 0 }, lastFeedPoll: { nil },
      pollFeeds: { _, _ in (0, 0) }, processOffers: { _ in (0, 0) })

    // The run Jon's first open starts syncs mail, but the morning still reads Ready.
    let firstOpenRun = storedRun(
      trigger: .open, startedAt: firstOpen, endedAt: firstOpen.addingTimeInterval(20),
      mail: .synced(1), feeds: .skippedFresh)
    store.save(firstOpenRun, now: firstOpen.addingTimeInterval(20))
    let openModel = MorningPrep(
      client: client, store: store, now: { firstOpen.addingTimeInterval(20) }, calendar: { testCalendar })
    #expect(openModel.todayStatus(at: firstOpen.addingTimeInterval(20)) == .ready(readyEnd))

    let laterSuccess = storedRun(
      trigger: .backgroundRefresh, startedAt: firstOpen.addingTimeInterval(60), endedAt: laterEnd,
      mail: .synced(0), feeds: .completed(succeeded: 9, attempted: 9))
    store.save(laterSuccess, now: laterEnd)
    let updatedModel = MorningPrep(client: client, store: store, now: { laterEnd }, calendar: { testCalendar })
    #expect(updatedModel.todayStatus(at: laterEnd) == .updated(laterEnd))

    let laterProblem = storedRun(
      trigger: .backgroundRefresh, startedAt: laterEnd.addingTimeInterval(60),
      endedAt: laterEnd.addingTimeInterval(4 * 60), mail: .notAuthorized,
      feeds: .completed(succeeded: 9, attempted: 9))
    store.save(laterProblem, now: laterProblem.endedAt!)
    let problemModel = MorningPrep(client: client, store: store, now: { laterProblem.endedAt! }, calendar: { testCalendar })
    #expect(problemModel.todayStatus(at: laterProblem.endedAt!) == .problem("Mail not updated: sign in to Gmail"))

    let marker = MorningPrepRun(
      trigger: .backgroundRefresh, startedAt: laterProblem.endedAt!, endedAt: laterProblem.endedAt!,
      state: .finished, outcome: .alreadyReady)
    store.save(marker, now: laterProblem.endedAt!)
    let markerModel = MorningPrep(client: client, store: store, now: { laterProblem.endedAt! }, calendar: { testCalendar })
    #expect(markerModel.todayStatus(at: laterProblem.endedAt!) == .problem("Mail not updated: sign in to Gmail"))
  }

  @Test("Settings run status covers ready, updated, not-ready, already-ready, and interrupted")
  func settingsRunStatus() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let testCalendar = calendar
    let firstOpen = calendar.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: 7))!
    let ready = storedRun(
      trigger: .automation, startedAt: firstOpen.addingTimeInterval(-10 * 60),
      endedAt: firstOpen.addingTimeInterval(-8 * 60), mail: .synced(2),
      feeds: .completed(succeeded: 9, attempted: 9))
    let updated = storedRun(
      trigger: .backgroundRefresh, startedAt: firstOpen, endedAt: firstOpen.addingTimeInterval(2 * 60),
      mail: .skippedFresh, feeds: .skippedFresh)
    let notReady = storedRun(
      trigger: .manual, startedAt: firstOpen.addingTimeInterval(-15 * 60),
      endedAt: firstOpen.addingTimeInterval(-14 * 60), mail: .failed("offline"),
      feeds: .completed(succeeded: 0, attempted: 0))
    let alreadyReady = MorningPrepRun(
      trigger: .backgroundRefresh, startedAt: firstOpen.addingTimeInterval(3 * 60),
      endedAt: firstOpen.addingTimeInterval(3 * 60), state: .finished, outcome: .alreadyReady)
    let interrupted = storedRun(
      trigger: .automation, startedAt: firstOpen.addingTimeInterval(4 * 60), endedAt: nil,
      mail: nil, feeds: nil, state: .interrupted)
    let joined = MorningPrepRun(
      trigger: .automation, startedAt: firstOpen.addingTimeInterval(5 * 60),
      endedAt: firstOpen.addingTimeInterval(5 * 60), state: .finished,
      outcome: .joined, joinedRunID: ready.id, mail: .outOfTime,
      feeds: .outOfTime, summaries: .outOfTime)
    let store = MorningPrepRecordStore.inMemory()
    store.recordFirstOpen(at: firstOpen, calendar: testCalendar)
    [ready, updated, notReady, alreadyReady, interrupted, joined].forEach { store.save($0, now: firstOpen) }
    let client = MorningPrepClient(
      lastMailSync: { nil }, syncMail: { 0 }, lastFeedPoll: { nil },
      pollFeeds: { _, _ in (0, 0) }, processOffers: { _ in (0, 0) })
    let model = MorningPrep(client: client, store: store, now: { firstOpen }, calendar: { testCalendar })

    #expect(model.status(for: ready) == .ready)
    #expect(model.status(for: updated) == .updated)
    #expect(model.status(for: notReady) == .notReady)
    #expect(model.status(for: alreadyReady) == .alreadyReady)
    #expect(model.status(for: interrupted) == .didntFinish)
    #expect(model.status(for: joined) == .joined)
    #expect(model.readyRun(on: model.days[0])?.id == ready.id)
  }

  @Test("Today status text covers ready, running, updated, and problems")
  func todayStatusLines() {
    let date = Date(timeIntervalSince1970: 1_800_000_000)
    let locale = Locale(identifier: "en_US")
    let time = date.formatted(.dateTime.hour().minute().locale(locale))

    #expect(MorningPrepTodayStatus.running.line() == "Catching up…")
    #expect(MorningPrepTodayStatus.ready(date).line(locale: locale) == "Ready at \(time)")
    #expect(MorningPrepTodayStatus.updated(date).line(locale: locale) == "Updated at \(time)")
    #expect(MorningPrepTodayStatus.problem("Mail not updated: sign in to Gmail").line() == "Mail not updated: sign in to Gmail")
  }

  private func storedRun(
    trigger: MorningPrepTrigger, startedAt: Date, endedAt: Date?,
    mail: MorningPrepMailResult?, feeds: MorningPrepFeedsResult?,
    state: MorningPrepRun.State = .finished
  ) -> MorningPrepRun {
    MorningPrepRun(
      trigger: trigger, startedAt: startedAt, endedAt: endedAt,
      state: state, mail: mail, feeds: feeds,
      summaries: endedAt == nil ? nil : .completed(done: 0, waiting: 0))
  }
}

private actor AsyncGate {
  private var entered = false
  private var entryWaiters: [CheckedContinuation<Void, Never>] = []
  private var waiters: [CheckedContinuation<Void, Never>] = []
  private var isReleased = false

  func pause() async {
    entered = true
    entryWaiters.forEach { $0.resume() }
    entryWaiters.removeAll()
    if isReleased { return }
    await withCheckedContinuation { waiters.append($0) }
  }

  func waitUntilEntered() async {
    if entered { return }
    await withCheckedContinuation { entryWaiters.append($0) }
  }

  func release() {
    isReleased = true
    waiters.forEach { $0.resume() }
    waiters.removeAll()
  }
}

private actor CancellationSleep {
  private var activeGate: AsyncGate?
  private var gateWaiters: [CheckedContinuation<Void, Never>] = []

  func sleep() async throws {
    let gate = AsyncGate()
    activeGate = gate
    gateWaiters.forEach { $0.resume() }
    gateWaiters.removeAll()
    await withTaskCancellationHandler {
      await gate.pause()
    } onCancel: {
      Task { await gate.release() }
    }
    throw CancellationError()
  }

  func waitUntilEntered() async {
    guard let gate = activeGate else {
      await withCheckedContinuation { gateWaiters.append($0) }
      return await waitUntilEntered()
    }
    await gate.waitUntilEntered()
  }
}

private func stillClock(
  at instant: ContinuousClock.Instant = ContinuousClock().now,
  sleep: CancellationSleep = CancellationSleep()
) -> MorningPrepClock {
  MorningPrepClock(now: { instant }, sleep: { _ in try await sleep.sleep() })
}

private actor ManualSleep {
  private var entered = false
  private var fired = false
  private var enteredWaiters: [CheckedContinuation<Void, Never>] = []
  private var fireWaiters: [CheckedContinuation<Void, Never>] = []

  func sleep(_ duration: Duration) async throws {
    entered = true
    enteredWaiters.forEach { $0.resume() }
    enteredWaiters.removeAll()
    if !fired {
      await withCheckedContinuation { fireWaiters.append($0) }
    }
    try Task.checkCancellation()
  }

  func waitUntilEntered() async {
    if entered { return }
    await withCheckedContinuation { enteredWaiters.append($0) }
  }

  func fire() {
    fired = true
    fireWaiters.forEach { $0.resume() }
    fireWaiters.removeAll()
  }
}
