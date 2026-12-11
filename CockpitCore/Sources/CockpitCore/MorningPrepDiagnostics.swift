import Foundation
import Synchronization

public struct MorningPrepSlowStatement: Codable, Equatable, Sendable {
  public let sql: String
  public let durationSeconds: Double
  public let ranAt: Date

  public init(sql: String, durationSeconds: Double, ranAt: Date) {
    self.sql = sql
    self.durationSeconds = durationSeconds
    self.ranAt = ranAt
  }
}

/// Captures only SQL text (never expanded arguments) while a morning-prep run is active.
enum MorningPrepStatementTrace {
  private struct State {
    var runID: UUID?
    var statements: [MorningPrepSlowStatement] = []
  }

  private static let state = Mutex(State())

  static func begin(_ runID: UUID) {
    state.withLock { $0 = State(runID: runID) }
  }

  static func record(sql: String, duration: Double, at date: Date = .now) {
    guard duration > 0.25 else { return }
    state.withLock { value in
      guard value.runID != nil else { return }
      value.statements.append(.init(sql: sql, durationSeconds: duration, ranAt: date))
      value.statements.sort { $0.durationSeconds > $1.durationSeconds }
      if value.statements.count > 10 { value.statements.removeLast(value.statements.count - 10) }
    }
  }

  /// The slowest statements so far, so a run the system stops before it finishes still keeps them.
  static func current(_ runID: UUID) -> [MorningPrepSlowStatement] {
    state.withLock { value in value.runID == runID ? value.statements : [] }
  }

  static func finish(_ runID: UUID) -> [MorningPrepSlowStatement] {
    state.withLock { value in
      guard value.runID == runID else { return [] }
      let result = value.statements
      value = State()
      return result
    }
  }
}
