import Foundation
import SQLiteData
import Synchronization

func measuredDatabaseWrite<Value: Sendable>(
  to database: any DatabaseWriter,
  clock: @escaping @Sendable () -> Double,
  record: @escaping @Sendable (MorningPrepWriteMeasurement) -> Void,
  _ operation: @escaping @Sendable (Database) throws -> Value
) async throws -> Value {
  let calledAt = clock()
  let closureTimes = Mutex((started: Double?.none, ended: Double?.none))
  do {
    let value = try await database.write { db in
      closureTimes.withLock { $0.started = clock() }
      defer { closureTimes.withLock { $0.ended = clock() } }
      return try operation(db)
    }
    recordMeasurementIfAvailable(closureTimes, calledAt: calledAt, clock: clock, record: record)
    return value
  } catch {
    recordMeasurementIfAvailable(
      closureTimes, calledAt: calledAt, clock: clock, record: record, recordQueuedFailure: true)
    throw error
  }
}

private func recordMeasurementIfAvailable(
  _ closureTimes: borrowing Mutex<(started: Double?, ended: Double?)>, calledAt: Double,
  clock: @Sendable () -> Double, record: (MorningPrepWriteMeasurement) -> Void,
  recordQueuedFailure: Bool = false
) {
  let times = closureTimes.withLock { $0 }
  if let startedAt = times.started, let endedAt = times.ended {
    record(.measure(writeCalledAt: calledAt, closureStartedAt: startedAt,
      closureEndedAt: endedAt, awaitReturnedAt: clock()))
  } else if recordQueuedFailure {
    // A cancelled queued write never entered its closure. Record its elapsed queue wait as a
    // rollback duration instead of losing the failed attempt from run diagnostics.
    let returnedAt = clock()
    record(.measure(writeCalledAt: calledAt, closureStartedAt: returnedAt,
      closureEndedAt: returnedAt, awaitReturnedAt: returnedAt))
  }
}
