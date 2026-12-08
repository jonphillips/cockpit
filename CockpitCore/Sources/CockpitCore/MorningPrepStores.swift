import Foundation
import Synchronization

/// Device-local history. Only trigger, timing, and step outcomes are retained; no content or
/// provider identifiers enter this store.
public struct MorningPrepRecordStore: Sendable {
  private let loadRecords: @Sendable () -> [MorningPrepRun]
  private let saveRecords: @Sendable ([MorningPrepRun]) -> Void
  private let loadDays: @Sendable () -> [MorningPrepDay]
  private let saveDays: @Sendable ([MorningPrepDay]) -> Void

  public init(
    loadRecords: @escaping @Sendable () -> [MorningPrepRun],
    saveRecords: @escaping @Sendable ([MorningPrepRun]) -> Void,
    loadDays: @escaping @Sendable () -> [MorningPrepDay] = { [] },
    saveDays: @escaping @Sendable ([MorningPrepDay]) -> Void = { _ in }
  ) {
    self.loadRecords = loadRecords
    self.saveRecords = saveRecords
    self.loadDays = loadDays
    self.saveDays = saveDays
  }

  public var records: [MorningPrepRun] { loadRecords() }
  public var days: [MorningPrepDay] { loadDays() }

  public func save(_ run: MorningPrepRun, now: Date) {
    var records = loadRecords().filter { now.timeIntervalSince($0.startedAt) < 14 * 24 * 60 * 60 }
    if let index = records.firstIndex(where: { $0.id == run.id }) { records[index] = run }
    else { records.append(run) }
    saveRecords(records.sorted { $0.startedAt > $1.startedAt })
  }

  public func recordFirstOpen(at date: Date, calendar inputCalendar: Calendar = .current) {
    var calendar = inputCalendar
    calendar.timeZone = inputCalendar.timeZone
    guard let fourAM = calendar.date(bySettingHour: 4, minute: 0, second: 0, of: date), date >= fourAM else { return }
    let day = calendar.startOfDay(for: date)
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.timeZone = calendar.timeZone
    formatter.dateFormat = "yyyy-MM-dd"
    let key = formatter.string(from: day)
    var days = loadDays()
    guard !days.contains(where: { $0.day == key && $0.timeZoneID == calendar.timeZone.identifier }) else { return }
    days.append(MorningPrepDay(day: key, timeZoneID: calendar.timeZone.identifier, firstOpenAt: date))
    saveDays(days.sorted { $0.firstOpenAt > $1.firstOpenAt }.prefix(14).map { $0 })
  }

  public static func live(defaults: UserDefaults = .standard) -> Self {
    let defaults = MorningPrepDefaults(defaults)
    return Self(
      loadRecords: {
        guard let data = defaults.value.data(forKey: "cockpit.morningPrep.runs") else { return [] }
        return (try? JSONDecoder().decode([MorningPrepRun].self, from: data)) ?? []
      },
      saveRecords: { value in
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.value.set(data, forKey: "cockpit.morningPrep.runs")
      },
      loadDays: {
        guard let data = defaults.value.data(forKey: "cockpit.morningPrep.days") else { return [] }
        return (try? JSONDecoder().decode([MorningPrepDay].self, from: data)) ?? []
      },
      saveDays: { value in
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.value.set(data, forKey: "cockpit.morningPrep.days")
      }
    )
  }

  public static func inMemory() -> Self {
    let records = Mutex<[MorningPrepRun]>([])
    let days = Mutex<[MorningPrepDay]>([])
    return Self(
      loadRecords: { records.withLock { $0 } },
      saveRecords: { newValue in records.withLock { $0 = newValue } },
      loadDays: { days.withLock { $0 } },
      saveDays: { newValue in days.withLock { $0 = newValue } }
    )
  }
}

/// Device-local explanation for why the backup request was refused. This is not synced or canonical data.
public struct MorningPrepScheduleStore: Sendable {
  private let loadFailure: @Sendable () -> String?
  private let writeFailure: @Sendable (String?) -> Void

  public init(
    loadFailure: @escaping @Sendable () -> String?,
    saveFailure writeFailure: @escaping @Sendable (String?) -> Void
  ) {
    self.loadFailure = loadFailure
    self.writeFailure = writeFailure
  }

  public var failure: String? { loadFailure() }
  public func saveFailure(_ failure: String?) { writeFailure(failure) }

  public static func live(defaults: UserDefaults = .standard) -> Self {
    let defaults = MorningPrepDefaults(defaults)
    return Self(
      loadFailure: { defaults.value.string(forKey: "cockpit.morningPrep.scheduleFailure") },
      saveFailure: { failure in
        defaults.value.set(failure, forKey: "cockpit.morningPrep.scheduleFailure")
      }
    )
  }

  public static func inMemory() -> Self {
    let failure = Mutex<String?>(nil)
    return Self(
      loadFailure: { failure.withLock { $0 } },
      saveFailure: { value in failure.withLock { $0 = value } }
    )
  }
}

private final class MorningPrepDefaults: @unchecked Sendable {
  let value: UserDefaults
  init(_ value: UserDefaults) { self.value = value }
}
