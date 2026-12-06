import Foundation

public enum MorningPrepSchedule {
  public static let firstDaytimeRefreshHour = 7
  public static let lastDaytimeRefreshHour = 22
  public static let daytimeRefreshInterval: TimeInterval = 2 * 60 * 60

  /// The next scheduled boundary, respecting local time and daylight-saving transitions.
  public static func nextRefresh(after date: Date, calendar: Calendar = .current) -> Date? {
    guard let nextMorning = calendar.nextDate(
      after: date,
      matching: DateComponents(hour: 5, minute: 30),
      matchingPolicy: .nextTime,
      repeatedTimePolicy: .first,
      direction: .forward
    ) else { return nil }

    guard let daytimeStart = calendar.date(
      bySettingHour: firstDaytimeRefreshHour, minute: 0, second: 0, of: date,
      matchingPolicy: .nextTime, repeatedTimePolicy: .first
    ), let daytimeEnd = calendar.date(
      bySettingHour: lastDaytimeRefreshHour, minute: 0, second: 0, of: date,
      matchingPolicy: .nextTime, repeatedTimePolicy: .first
    ) else { return nextMorning }

    let proposedDaytimeRefresh = max(date.addingTimeInterval(daytimeRefreshInterval), daytimeStart)
    guard proposedDaytimeRefresh <= daytimeEnd else { return nextMorning }
    return min(nextMorning, proposedDaytimeRefresh)
  }
}

public enum MorningPrepRunStatus: Equatable, Sendable {
  case alreadyReady
  case ready
  case updated
  case notReady
}
