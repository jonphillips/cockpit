import Foundation

extension MorningPrep {
  public func recordOpen(at date: Date? = nil, calendar: Calendar = .current) {
    store.recordFirstOpen(at: date ?? now(), calendar: calendar)
    days = store.days
  }

  public func readyRun(on day: MorningPrepDay) -> MorningPrepRun? {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: day.timeZoneID) ?? .current
    return records.first { run in
      isReadyCandidate(run, on: day.firstOpenAt, calendar: calendar)
        && (run.endedAt.map { $0 < day.firstOpenAt } ?? false)
    }
  }

  public func scheduleNextRefresh() async {
    guard let date = MorningPrepSchedule.nextRefresh(after: now(), calendar: calendar()) else {
      setScheduleFailure("Could not calculate the next refresh time.")
      return
    }
    do {
      try await scheduler.schedule(date)
      setScheduleFailure(nil)
    } catch {
      setScheduleFailure(error.localizedDescription)
    }
  }

  private func setScheduleFailure(_ failure: String?) {
    scheduleFailure = failure
    scheduleStore.saveFailure(failure)
  }

  public func todayStatus(at date: Date? = nil) -> MorningPrepTodayStatus? {
    let date = date ?? now()
    if isRunning { return .running }
    let localCalendar = calendar()
    // An "already ready" marker did no work, so it never sets the line's time or state.
    let todayRuns = records.filter {
      $0.outcome == nil && localCalendar.isDate($0.startedAt, inSameDayAs: date)
    }
      .sorted { $0.startedAt > $1.startedAt }
    guard let latest = todayRuns.first else { return nil }
    if latest.state == .interrupted { return .problem("Update didn't finish") }
    if let day = days.first(where: { localCalendar.isDate($0.firstOpenAt, inSameDayAs: date) }),
      let ready = readyRun(on: day) {
      // Opening the app starts a run of its own, so the run Jon's first open started keeps the Ready line.
      // Any later run that did work replaces it.
      let firstOpenRun = todayRuns.last { $0.trigger == .open && $0.startedAt >= day.firstOpenAt }
      if latest.startedAt <= (ready.endedAt ?? .distantPast) || latest.id == firstOpenRun?.id {
        return .ready(ready.endedAt ?? latest.endedAt ?? date)
      }
    }
    if let problem = problemLine(for: latest) { return .problem(problem) }
    guard let endedAt = latest.endedAt else { return .problem("Update didn't finish") }
    return .updated(endedAt)
  }

  public func status(for run: MorningPrepRun) -> MorningPrepRunStatus {
    if run.outcome == .alreadyReady { return .alreadyReady }
    if run.outcome == .joined { return .joined }
    if run.state == .interrupted || (run.state == .running && activeRunID != run.id) { return .didntFinish }
    if run.state == .running { return .running }
    guard let day = days.first(where: { value in
      var localCalendar = Calendar(identifier: .gregorian)
      localCalendar.timeZone = TimeZone(identifier: value.timeZoneID) ?? .current
      return localCalendar.isDate(run.startedAt, inSameDayAs: value.firstOpenAt)
    }) else { return .notReady }
    if readyRun(on: day)?.id == run.id { return .ready }
    return run.startedAt >= day.firstOpenAt ? .updated : .notReady
  }

  func readyUnattendedRun(at date: Date) -> MorningPrepRun? {
    let localCalendar = calendar()
    return records.first { run in
      isReadyCandidate(run, on: date, calendar: localCalendar)
    }
  }

  func isReadyCandidate(_ run: MorningPrepRun, on date: Date, calendar: Calendar) -> Bool {
    guard run.outcome == nil, run.trigger.isUnattended, run.state == .finished,
      let endedAt = run.endedAt,
      calendar.isDate(endedAt, inSameDayAs: date),
      calendar.component(.hour, from: endedAt) >= 4,
      run.mail == .skippedFresh || isSynced(run.mail),
      case .completed(_, _)? = run.feeds
    else { return false }
    return true
  }

  private func isSynced(_ result: MorningPrepMailResult?) -> Bool {
    if case .synced = result { return true }
    return false
  }

  private func problemLine(for run: MorningPrepRun) -> String? {
    switch run.mail {
    case .notAuthorized:
      return "Mail not updated: sign in to Gmail"
    case let .failed(message):
      return "Mail not updated: \(message)"
    case .outOfTime:
      return "Mail not updated: out of time"
    default:
      break
    }
    switch run.feeds {
    case let .completed(succeeded, attempted) where succeeded < attempted:
      let failed = attempted - succeeded
      return "\(failed) of \(attempted) feeds didn't load"
    case .outOfTime:
      return "Feeds not updated: out of time"
    default:
      return nil
    }
  }
}
