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
  let value = try await database.write { db in
    closureTimes.withLock { $0.started = clock() }
    defer { closureTimes.withLock { $0.ended = clock() } }
    return try operation(db)
  }
  let times = closureTimes.withLock { $0 }
  if let startedAt = times.started, let endedAt = times.ended {
    record(.measure(writeCalledAt: calledAt, closureStartedAt: startedAt,
      closureEndedAt: endedAt, awaitReturnedAt: clock()))
  }
  return value
}
