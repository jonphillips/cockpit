import Foundation

extension MorningPrep {
  func start(
    _ request: MorningPrepRequest, following joinedID: UUID? = nil
  ) async -> MorningPrepRun {
    let id = UUID()
    let runID = UUID()
    let task = Task { await self.execute(request, id: runID) }
    activeTask = task
    activeTrigger = request.trigger
    activeID = id
    activeRunID = runID
    if let joinedID { followUp = (joinedID, task) }
    isRunning = true
    let result = await task.value
    if activeID == id {
      activeTask = nil
      activeTrigger = nil
      activeID = nil
      activeRunID = nil
      isRunning = false
      records = store.records
      days = store.days
    }
    return result
  }

  func execute(_ request: MorningPrepRequest, id: UUID) async -> MorningPrepRun {
    let started = now()
    let budget = request.timeBudget ?? (request.trigger.isUnattended ? Self.unattendedBudget : nil)
    let deadline = budget.map { monotonicNow().advanced(by: $0) }
    var run = MorningPrepRun(id: id, trigger: request.trigger, startedAt: started)
    MorningPrepStatementTrace.begin(id)
    store.save(run, now: started)

    let mailStartedAt = now()
    run.mailStartedAt = mailStartedAt
    persist(run)
    let mailDeadline: ContinuousClock.Instant? = if let deadline {
      min(deadline, monotonicNow().advanced(by: Self.unattendedMailShare))
    } else {
      nil
    }
    let mail = await executeMail(request, startedAt: mailStartedAt, deadline: mailDeadline) { value in
      self.recordMailProgress(runID: id, value: value)
    }
    run.mailBreakdown = store.records.first(where: { $0.id == id })?.mailBreakdown
    run.mail = mail.result
    run.mailEndedAt = mail.endedAt
    run.slowStatements = MorningPrepStatementTrace.current(id)
    persist(run)

    if request.trigger.appliesPolicies {
      run.policiesStartedAt = now()
      persist(run)
      if let apply = client.applyPoliciesWithResult {
        run.policyResult = await apply()
      } else {
        await client.applyPolicies()
      }
      run.policiesEndedAt = now()
      persist(run)
    }

    let feedsStartedAt = now()
    run.feedsStartedAt = feedsStartedAt
    persist(run)
    let feeds = await executeFeeds(request, startedAt: feedsStartedAt, deadline: deadline) { value in
      self.recordFeedsProgress(runID: id, value: value)
    }
    run.feedsBreakdown = store.records.first(where: { $0.id == id })?.feedsBreakdown
    run.feeds = feeds.result
    run.feedsEndedAt = feeds.endedAt
    run.slowStatements = MorningPrepStatementTrace.current(id)
    persist(run)

    let summariesStartedAt = now()
    run.summariesStartedAt = summariesStartedAt
    persist(run)
    let summaries = await executeSummaries(request, startedAt: summariesStartedAt, deadline: deadline)
    run.summaries = summaries.result
    run.summariesEndedAt = summaries.endedAt
    run.endedAt = now()
    run.state = .finished
    run.slowStatements = MorningPrepStatementTrace.finish(id)
    persist(run)
    return run
  }

  private func executeMail(
    _ request: MorningPrepRequest, startedAt: Date, deadline: ContinuousClock.Instant?,
    progress: @escaping @MainActor @Sendable (GmailInboxProgress) -> Void
  ) async -> (result: MorningPrepMailResult, startedAt: Date, endedAt: Date) {
    let result: MorningPrepMailResult
    do {
      let last = try await client.lastMailSync()
      let shouldSync = !request.trigger.skipsFreshData || GmailAutoSyncPolicy.shouldSync(
        lastSyncedAt: last, now: now(), isSyncing: false)
      if !shouldSync { result = .skippedFresh }
      else if hasExpired(deadline) { result = .outOfTime }
      else {
        do {
          let count = try await withTimeBudget(until: deadline, now: monotonicNow) {
            if let syncMailWithProgress = self.client.syncMailWithProgress {
              return try await syncMailWithProgress(GmailInboxProgressReporter(report: progress))
            }
            return try await self.client.syncMail()
          }
          result = .synced(count)
        } catch MorningPrepAuthorizationError.notAuthorized { result = .notAuthorized }
        catch is MorningPrepTimeBudgetExpired { result = .outOfTime }
        catch { result = hasExpired(deadline) ? .outOfTime : .failed(error.localizedDescription) }
      }
    } catch { result = .failed(error.localizedDescription) }
    return (result, startedAt, now())
  }

  private func executeFeeds(
    _ request: MorningPrepRequest, startedAt: Date, deadline: ContinuousClock.Instant?,
    progress: @escaping @MainActor @Sendable (MorningPrepWriteBreakdown) -> Void
  ) async -> (result: MorningPrepFeedsResult, startedAt: Date, endedAt: Date) {
    let result: MorningPrepFeedsResult
    do {
      let last = try await client.lastFeedPoll()
      if request.trigger.skipsFreshData, let last, now().timeIntervalSince(last) < Self.feedsFreshness {
        result = .skippedFresh
      } else if hasExpired(deadline) {
        result = .outOfTime
      } else {
        let values = try await withTimeBudget(until: deadline, now: monotonicNow) {
          if let pollFeedsWithProgress = self.client.pollFeedsWithProgress {
            let reporter = MorningPrepWriteProgressReporter(report: progress)
            return await pollFeedsWithProgress(4, .seconds(10), reporter)
          }
          return await self.client.pollFeeds(4, .seconds(10))
        }
        result = .completed(succeeded: values.succeeded, attempted: values.attempted)
      }
    } catch is MorningPrepTimeBudgetExpired { result = .outOfTime }
    catch { result = .completed(succeeded: 0, attempted: 0) }
    return (result, startedAt, now())
  }

  private func executeSummaries(
    _ request: MorningPrepRequest, startedAt: Date, deadline: ContinuousClock.Instant?
  ) async -> (result: MorningPrepSummariesResult, startedAt: Date, endedAt: Date) {
    let result: MorningPrepSummariesResult
    if request.trigger.skipsFreshData, hasFreshSummary(now: startedAt) {
      result = .skipped
    } else if hasExpired(deadline) {
      result = .outOfTime
    } else {
      do {
        let values = try await withTimeBudget(until: deadline, now: monotonicNow) { await self.client.processOffers(10) }
        result = .completed(done: values.done, waiting: values.waiting)
      } catch is MorningPrepTimeBudgetExpired { result = .outOfTime }
      catch { result = .completed(done: 0, waiting: 0) }
    }
    return (result, startedAt, now())
  }

  private func hasExpired(_ deadline: ContinuousClock.Instant?) -> Bool {
    deadline.map { monotonicNow() >= $0 } ?? false
  }

  private func persist(_ run: MorningPrepRun) { store.save(run, now: now()) }

  private func recordMailProgress(runID: UUID, value: GmailInboxProgress) {
    guard var run = store.records.first(where: { $0.id == runID }) else { return }
    run.mailBreakdown = value
    persist(run)
    records = store.records
  }

  private func recordFeedsProgress(runID: UUID, value: MorningPrepWriteBreakdown) {
    guard var run = store.records.first(where: { $0.id == runID }) else { return }
    run.feedsBreakdown = value
    persist(run)
    records = store.records
  }

  private func hasFreshSummary(now: Date) -> Bool {
    store.records.contains { run in
      guard run.state == .finished, let endedAt = run.endedAt,
        now.timeIntervalSince(endedAt) >= 0,
        now.timeIntervalSince(endedAt) < 30 * 60,
        case let .completed(done, _)? = run.summaries
      else { return false }
      return done > 0
    }
  }
}

private struct MorningPrepTimeBudgetExpired: Error {}

private func withTimeBudget<T: Sendable>(
  until deadline: ContinuousClock.Instant?, now: @escaping @Sendable () -> ContinuousClock.Instant,
  operation: @escaping @Sendable () async throws -> T
) async throws -> T {
  guard let deadline else { return try await operation() }
  let duration = now().duration(to: deadline)
  guard duration > .zero else { throw MorningPrepTimeBudgetExpired() }
  return try await withThrowingTaskGroup(of: T.self) { group in
    group.addTask { try await operation() }
    group.addTask {
      try await Task.sleep(for: duration)
      throw MorningPrepTimeBudgetExpired()
    }
    let result: T?
    do {
      result = try await group.next()
    } catch {
      group.cancelAll()
      throw error
    }
    guard let result else { throw MorningPrepTimeBudgetExpired() }
    group.cancelAll()
    return result
  }
}
