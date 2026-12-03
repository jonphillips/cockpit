import Foundation

public enum TodayArrivalLabel {
  public static func text(
    _ date: Date,
    now: Date = .now,
    calendar: Calendar = .current,
    locale: Locale = .current
  ) -> String {
    if calendar.isDate(date, inSameDayAs: now) {
      var style = Date.FormatStyle.dateTime.hour().minute().locale(locale)
      style.calendar = calendar
      style.timeZone = calendar.timeZone
      return date.formatted(style)
    }

    let dateDay = calendar.startOfDay(for: date)
    let nowDay = calendar.startOfDay(for: now)
    let daysBack = calendar.dateComponents([.day], from: dateDay, to: nowDay).day ?? 0

    if daysBack > 0 && daysBack < 7 {
      var style = Date.FormatStyle.dateTime.weekday(.abbreviated).locale(locale)
      style.calendar = calendar
      style.timeZone = calendar.timeZone
      return date.formatted(style)
    }

    let dateYear = calendar.component(.year, from: date)
    let nowYear = calendar.component(.year, from: now)
    var style = Date.FormatStyle.dateTime.month(.abbreviated).day().locale(locale)
    style.calendar = calendar
    style.timeZone = calendar.timeZone
    if date < nowDay && dateYear < nowYear {
      return date.formatted(style.year())
    }
    return date.formatted(style)
  }
}
