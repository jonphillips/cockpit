import Foundation
import Observation

@MainActor
@Observable
public final class MorningPrep {
  public static let unattendedBudget: Duration = .seconds(20)
  public static let unattendedMailShare: Duration = .seconds(12)
  public static let mailFreshness: TimeInterval = 5 * 60
  public static let feedsFreshness: TimeInterval = 30 * 60

  public internal(set) var records: [MorningPrepRun]
  public internal(set) var days: [MorningPrepDay]
  public internal(set) var isRunning = false
  public internal(set) var scheduleFailure: String?

  let client: MorningPrepClient
  let scheduler: MorningPrepSchedulerClient
  let scheduleStore: MorningPrepScheduleStore
  let store: MorningPrepRecordStore
  let now: @Sendable () -> Date
  let calendar: @Sendable () -> Calendar
  let monotonicNow: @Sendable () -> ContinuousClock.Instant
  var activeTask: Task<MorningPrepRun, Never>?
  var activeTrigger: MorningPrepTrigger?
  var activeID: UUID?
  var activeRunID: UUID?
  var sceneWasActive = false
  /// The one follow-up started after the run `joinedID` finished; later waiters on that run join it.
  var followUp: (joinedID: UUID, task: Task<MorningPrepRun, Never>)?

  public init(
    client: MorningPrepClient,
    scheduler: MorningPrepSchedulerClient = .init(schedule: { _ in }),
    scheduleStore: MorningPrepScheduleStore = .live(),
    store: MorningPrepRecordStore = .live(),
    now: @escaping @Sendable () -> Date = Date.init,
    calendar: @escaping @Sendable () -> Calendar = { .current },
    monotonicNow: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock().now }
  ) {
    self.client = client
    self.scheduler = scheduler
    self.scheduleStore = scheduleStore
    self.store = store
    self.now = now
    self.calendar = calendar
    self.monotonicNow = monotonicNow
    self.scheduleFailure = scheduleStore.failure
    self.records = store.records.map { run in
      guard run.state == .running else { return run }
      var interrupted = run
      interrupted.state = .interrupted
      store.save(interrupted, now: now())
      return interrupted
    }
    self.days = store.days
  }

  public func run(_ request: MorningPrepRequest) async -> MorningPrepRun {
    if await client.isWaitingForDownload() {
      let date = now()
      var run = MorningPrepRun(trigger: request.trigger, startedAt: date, endedAt: date, state: .finished)
      run.mail = .failed("Waiting for the first iCloud download.")
      store.save(run, now: date)
      records = store.records
      return run
    }
    if request.trigger == .backgroundRefresh { await scheduleNextRefresh() }
    if let activeTask, let activeID {
      return await joinOrStart(request, activeTask: activeTask, activeID: activeID)
    }
    let currentTime = now()
    let isBeforeDaytimeRefresh = calendar().component(.hour, from: currentTime)
      < MorningPrepSchedule.firstDaytimeRefreshHour
    if request.trigger == .backgroundRefresh, isBeforeDaytimeRefresh,
      readyUnattendedRun(at: currentTime) != nil {
      let startedAt = currentTime
      let alreadyReady = MorningPrepRun(
        trigger: .backgroundRefresh, startedAt: startedAt, endedAt: startedAt,
        state: .finished, outcome: .alreadyReady)
      store.save(alreadyReady, now: startedAt)
      records = store.records
      days = store.days
      return alreadyReady
    }
    return await start(request)
  }

}
