import Foundation
import OfferWatchSupport

enum OfferWatchReportError: Error { case invalidArguments }

enum OfferWatchReport {
  // The trial's proposed minimum observation window is two weeks.
  private static let defaultWindowDays = 14

  static func write(args: [String], store: OfferWatchStore) throws {
    var days = defaultWindowDays
    if let index = args.firstIndex(of: "--days") {
      guard args.indices.contains(index + 1), let parsed = Int(args[index + 1]), parsed > 0 else { throw OfferWatchReportError.invalidArguments }
      days = parsed
    } else if !args.isEmpty { throw OfferWatchReportError.invalidArguments }
    let state = try store.loadState()
    let since = Date.now.addingTimeInterval(-Double(days) * 24 * 60 * 60)
    let entries = state.ledger.filter { $0.recordedAt >= since && $0.route == .filter }
      .sorted { $0.recordedAt < $1.recordedAt }
    var lines = ["# Offer Watch filter trial", "", "Window: last \(days) days", "", "## Would alert", "",
      "| Date | Sender | Subject | Kind | Title | When | Deadline | Evidence | Delay | Wanted? |",
      "|---|---|---|---|---|---|---|---|---:|---|"]
    for row in entries where row.outcome == .filterWouldAlert || ((row.outcome == .sent || row.outcome == .passive) && row.route == .filter) {
      lines.append("| \(row.recordedAt.formatted(.iso8601)) | \(cell(row.sender)) | \(cell(row.subject)) | \(cell(row.kind)) | \(cell(row.title)) | \(cell(row.when)) | \(cell(row.deadline)) | \(cell(row.evidence)) | \(row.verdictDelay.map { String(format: "%.0fs", $0) } ?? "") | |")
    }
    lines += ["", "## Model said no", ""]
    for row in entries where row.outcome == .filterNo || row.outcome == .rejectedEvidence || row.outcome == .modelUnavailable {
      lines.append("- \(row.recordedAt.formatted(.iso8601)) · \(cell(row.sender)) · \(cell(row.subject)) — \(row.outcome.rawValue): \(cell(row.reason))")
    }
    lines += ["", "## Interrupted messages", ""]
    for row in state.ledger where row.outcome == .interrupted {
      lines.append("- \(row.recordedAt.formatted(.iso8601)) · \(cell(row.sender)) · \(cell(row.subject)) (\(row.messageID))")
    }
    lines += ["", "## Bulk mail that failed the gate", ""]
    for row in entries where row.outcome == .gateRejected && row.bulkMail == true {
      lines.append("- \(cell(row.sender)) · \(cell(row.subject))")
    }
    lines += ["", "## Daily counts", ""]
    let daysByDate = Dictionary(grouping: entries) { Calendar.current.startOfDay(for: $0.recordedAt) }
    for date in daysByDate.keys.sorted() {
      let rows = daysByDate[date] ?? []
      lines.append("- \(date.formatted(.iso8601)) — \(rows.count) screened, \(rows.filter { $0.outcome == .filterWouldAlert || (($0.outcome == .sent || $0.outcome == .passive) && $0.route == .filter) }.count) would alert, \(rows.filter { $0.outcome == .filterNo }.count) no, \(rows.filter { $0.outcome == .modelUnavailable }.count) modelUnavailable")
    }
    let gaps = (state.cursorGaps ?? []).filter { $0 >= since }
    lines += ["", "Cursor gaps: \(gaps.count)", ""]
    for gap in gaps { lines.append("- \(gap.formatted(.iso8601))") }
    let url = store.directory.appending(path: "report.md")
    try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
    try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    print(url.path)
  }

  private static func cell(_ value: String?) -> String {
    (value ?? "").replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ")
  }
}
