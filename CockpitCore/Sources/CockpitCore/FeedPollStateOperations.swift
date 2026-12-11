import Foundation
import SQLiteData

public struct FeedRequestTimeout: LocalizedError, Sendable {
  public init() {}
  public var errorDescription: String? { "The feed request exceeded its 10-second time limit." }
}

extension FeedIngestor {
  public static func recordTimeout(
    stream: Stream, in database: any DatabaseWriter,
    writeClock: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime },
    recordWrite: @escaping @Sendable (MorningPrepWriteMeasurement) -> Void = { _ in }
  ) async {
    await recordTimeout(stream: stream, in: database, onlyIfUnchangedFrom: nil, compare: false,
      writeClock: writeClock, recordWrite: recordWrite)
  }

  public static func recordTimeout(
    stream: Stream, ifUnchangedFrom previousState: StreamPollState?, in database: any DatabaseWriter,
    writeClock: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime },
    recordWrite: @escaping @Sendable (MorningPrepWriteMeasurement) -> Void = { _ in }
  ) async {
    await recordTimeout(stream: stream, in: database, onlyIfUnchangedFrom: previousState, compare: true,
      writeClock: writeClock, recordWrite: recordWrite)
  }

  private static func recordTimeout(
    stream: Stream, in database: any DatabaseWriter,
    onlyIfUnchangedFrom previousState: StreamPollState?, compare: Bool,
    writeClock: @escaping @Sendable () -> Double, recordWrite: @escaping @Sendable (MorningPrepWriteMeasurement) -> Void
  ) async {
    let description = FeedRequestTimeout().localizedDescription
    try? await measuredDatabaseWrite(to: database, clock: writeClock, record: recordWrite) { db in
      let previous = try StreamPollState.find(stream.id).fetchOne(db)
      if compare, previous != previousState { return }
      try StreamPollState.upsert {
        StreamPollState.Draft(
          streamID: stream.id, health: .failed,
          lastReceivedAt: previous?.lastReceivedAt,
          consecutiveFailureCount: (previous?.consecutiveFailureCount ?? 0) + 1,
          lastFailureDescription: description
        )
      }.execute(db)
    }
  }
}
