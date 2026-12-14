import Foundation

public struct MorningPrepWriteMeasurement: Codable, Equatable, Sendable {
  public let waitSeconds: Double
  public let workSeconds: Double
  public let returnSeconds: Double
  public var totalSeconds: Double { waitSeconds + workSeconds + returnSeconds }

  public init(waitSeconds: Double, workSeconds: Double, returnSeconds: Double) {
    self.waitSeconds = waitSeconds
    self.workSeconds = workSeconds
    self.returnSeconds = returnSeconds
  }

  public static func measure(
    writeCalledAt: Double, closureStartedAt: Double, closureEndedAt: Double, awaitReturnedAt: Double
  ) -> Self {
    Self(waitSeconds: max(0, closureStartedAt - writeCalledAt),
      workSeconds: max(0, closureEndedAt - closureStartedAt),
      returnSeconds: max(0, awaitReturnedAt - closureEndedAt))
  }
}

public struct MorningPrepWriteBreakdown: Codable, Equatable, Sendable {
  public var commits: Int
  public var writeWaitSeconds: Double
  public var writeWorkSeconds: Double
  public var writeReturnSeconds: Double
  public var slowestWrite: MorningPrepWriteMeasurement?
  public var rolledBack: Int?
  public var rolledBackMessages: Int?
  public var rolledBackSeconds: Double?

  public init(
    commits: Int = 0, writeWaitSeconds: Double = 0, writeWorkSeconds: Double = 0,
    writeReturnSeconds: Double = 0, slowestWrite: MorningPrepWriteMeasurement? = nil,
    rolledBack: Int? = nil, rolledBackMessages: Int? = nil, rolledBackSeconds: Double? = nil
  ) {
    self.commits = commits
    self.writeWaitSeconds = writeWaitSeconds
    self.writeWorkSeconds = writeWorkSeconds
    self.writeReturnSeconds = writeReturnSeconds
    self.slowestWrite = slowestWrite
    self.rolledBack = rolledBack
    self.rolledBackMessages = rolledBackMessages
    self.rolledBackSeconds = rolledBackSeconds
  }

  public mutating func record(_ measurement: MorningPrepWriteMeasurement) {
    commits += 1
    writeWaitSeconds += measurement.waitSeconds
    writeWorkSeconds += measurement.workSeconds
    writeReturnSeconds += measurement.returnSeconds
    if measurement.totalSeconds > (slowestWrite?.totalSeconds ?? 0) { slowestWrite = measurement }
  }

  public mutating func recordRollback(_ measurement: MorningPrepWriteMeasurement, messages: Int) {
    rolledBack = (rolledBack ?? 0) + 1
    rolledBackMessages = (rolledBackMessages ?? 0) + messages
    rolledBackSeconds = (rolledBackSeconds ?? 0) + measurement.totalSeconds
  }
}
