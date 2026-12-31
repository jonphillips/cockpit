import Foundation

actor MorningPrepJoinRace {
  private var continuation: CheckedContinuation<MorningPrepRun?, Never>?
  private var didResolve = false
  private var resolvedResult: MorningPrepRun?
  private var sleepTask: Task<Void, Never>?

  func installSleep(_ task: Task<Void, Never>) {
    if didResolve { task.cancel() }
    else { sleepTask = task }
  }

  func install(_ continuation: CheckedContinuation<MorningPrepRun?, Never>) {
    if didResolve {
      continuation.resume(returning: resolvedResult)
      return
    }
    self.continuation = continuation
  }

  func resolve(_ result: MorningPrepRun?) {
    guard !didResolve else { return }
    didResolve = true
    resolvedResult = result
    sleepTask?.cancel()
    sleepTask = nil
    continuation?.resume(returning: result)
    continuation = nil
  }
}

extension MorningPrep {
  func joinOrStart(
    _ request: MorningPrepRequest, activeTask: Task<MorningPrepRun, Never>, activeID: UUID
  ) async -> MorningPrepRun {
    let joinedID = activeID
    let joinedRunID = self.activeRunID
    let joinedTrigger = self.activeTrigger
    let existing: MorningPrepRun
    if request.trigger.isUnattended {
      let arrivedAt = now()
      let budget = request.timeBudget ?? Self.unattendedBudget
      let completed = await joinedResult(activeTask, within: budget)
      let observed = joinedRunID.flatMap { id in store.records.first { $0.id == id } }
      let source = completed ?? observed
      var joined = MorningPrepRun(
        trigger: request.trigger, startedAt: arrivedAt, endedAt: now(), state: .finished,
        outcome: .joined, joinedRunID: joinedRunID,
        mail: source?.mail ?? .outOfTime,
        feeds: source?.feeds ?? .outOfTime,
        summaries: source?.summaries ?? .outOfTime,
        mailBreakdown: source?.mailBreakdown,
        feedsBreakdown: source?.feedsBreakdown,
        slowStatements: source?.slowStatements,
        mailStartedAt: source?.mailStartedAt, mailEndedAt: source?.mailEndedAt,
        policiesStartedAt: source?.policiesStartedAt, policiesEndedAt: source?.policiesEndedAt,
        feedsStartedAt: source?.feedsStartedAt, feedsEndedAt: source?.feedsEndedAt,
        summariesStartedAt: source?.summariesStartedAt, summariesEndedAt: source?.summariesEndedAt
      )
      if completed == nil {
        if joined.mailEndedAt == nil { joined.mail = .outOfTime }
        if joined.feedsEndedAt == nil { joined.feeds = .outOfTime }
        if joined.summariesEndedAt == nil { joined.summaries = .outOfTime }
      }
      store.save(joined, now: joined.endedAt ?? now())
      records = store.records
      days = store.days
      guard let completed else { return joined }
      existing = completed
    } else {
      existing = await activeTask.value
    }
    if let followUp, followUp.joinedID == joinedID { return await followUp.task.value }
    if self.activeID != nil, self.activeID != joinedID { return await run(request) }
    let needsPolicyPass = joinedTrigger?.isUnattended == true && request.trigger.appliesPolicies
    let bypassSkippedFreshData = !request.trigger.skipsFreshData &&
      (existing.mail == .skippedFresh || existing.feeds == .skippedFresh)
    if needsPolicyPass || bypassSkippedFreshData { return await start(request, following: joinedID) }
    return existing
  }

  private func joinedResult(
    _ task: Task<MorningPrepRun, Never>, within budget: Duration
  ) async -> MorningPrepRun? {
    await withCheckedContinuation { continuation in
      let race = MorningPrepJoinRace()
      Task {
        await race.install(continuation)
        await race.resolve(await task.value)
      }
      let sleepTask = Task {
        try? await self.clock.sleep(budget)
        await race.resolve(nil)
      }
      Task { await race.installSleep(sleepTask) }
    }
  }
}
