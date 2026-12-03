import CockpitCore
import Foundation
import Testing

@Suite("Today arrival label")
struct TodayArrivalLabelTests {
  private var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
  }

  private var locale: Locale { Locale(identifier: "en_US_POSIX") }

  @Test("today shows time and the previous six calendar days show weekday")
  func todayAndRecentDays() {
    let now = date(2026, 11, 20, 1, 0)

    #expect(TodayArrivalLabel.text(date(2026, 11, 20, 0, 15), now: now, calendar: calendar, locale: locale) == "12:15\u{202F}AM")
    #expect(TodayArrivalLabel.text(date(2026, 11, 14, 23, 30), now: now, calendar: calendar, locale: locale) == "Sat")
  }

  @Test("six and seven calendar days remain distinct across a 24-hour boundary")
  func calendarDayCutoff() {
    let now = date(2026, 11, 20, 1, 0)

    #expect(TodayArrivalLabel.text(date(2026, 11, 14, 1, 1), now: now, calendar: calendar, locale: locale) == "Sat")
    #expect(TodayArrivalLabel.text(date(2026, 11, 13, 23, 59), now: now, calendar: calendar, locale: locale) == "Nov 13")
  }

  @Test("older year includes year and New Year's crossing stays a weekday")
  func yearBoundary() {
    let now = date(2026, 1, 2, 9, 0)

    #expect(TodayArrivalLabel.text(date(2025, 12, 31, 12, 0), now: now, calendar: calendar, locale: locale) == "Wed")
    #expect(TodayArrivalLabel.text(date(2025, 11, 12, 12, 0), now: now, calendar: calendar, locale: locale) == "Nov 12, 2025")
  }

  @Test("future calendar day from clock skew shows month and day")
  func futureDay() {
    let now = date(2026, 11, 20, 1, 0)

    #expect(TodayArrivalLabel.text(date(2026, 11, 25, 12, 0), now: now, calendar: calendar, locale: locale) == "Nov 25")
  }

  private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
  }
}
