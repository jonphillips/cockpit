import Foundation
import Synchronization

public enum MorningPrepTrigger: String, Codable, Sendable {
  case open
  case manual
  case manualPrepare
  case automation
  case backgroundRefresh

  var isUnattended: Bool { self == .automation || self == .backgroundRefresh }
  var appliesPolicies: Bool { self == .open || self == .manual }
  var skipsFreshData: Bool { self != .manual && self != .manualPrepare }
}

public struct MorningPrepRequest: Sendable {
  public let trigger: MorningPrepTrigger
  public let timeBudget: Duration?

  public init(trigger: MorningPrepTrigger, timeBudget: Duration? = nil) {
    self.trigger = trigger
    self.timeBudget = timeBudget
  }
}

/// How Settings › Morning prep labels one recorded run.
public enum MorningPrepRunStatus: Equatable, Sendable {
  case alreadyReady
  case ready
  case updated
  case notReady
  case running
  case didntFinish
  case joined
}

public struct MorningPrepSchedulerClient: Sendable {
  public var schedule: @MainActor @Sendable (Date) async throws -> Void

  public init(schedule: @escaping @MainActor @Sendable (Date) async throws -> Void) {
    self.schedule = schedule
  }
}

public enum MorningPrepTodayStatus: Equatable, Sendable {
  case running
  case ready(Date)
  case updated(Date)
  case problem(String)

  public func line(locale: Locale = .current) -> String {
    let time = Date.FormatStyle.dateTime.hour().minute().locale(locale)
    switch self {
    case .running:
      return "Catching up…"
    case let .ready(date):
      return "Ready at \(date.formatted(time))"
    case let .updated(date):
      return "Updated at \(date.formatted(time))"
    case let .problem(message):
      return message
    }
  }
}

public enum MorningPrepMailResult: Codable, Equatable, Sendable {
  case synced(Int)
  case skippedFresh
  case notAuthorized
  case failed(String)
  case outOfTime
}

public enum MorningPrepFeedsResult: Codable, Equatable, Sendable {
  case completed(succeeded: Int, attempted: Int)
  case skippedFresh
  case outOfTime
}

public enum MorningPrepSummariesResult: Codable, Equatable, Sendable {
  case completed(done: Int, waiting: Int)
  case skipped
  case outOfTime
}

public struct MorningPrepRun: Codable, Equatable, Identifiable, Sendable {
  public enum State: String, Codable, Sendable { case running, finished, interrupted }
  public enum Outcome: String, Codable, Sendable { case alreadyReady, joined }

  public let id: UUID
  public let trigger: MorningPrepTrigger
  public let startedAt: Date
  public var endedAt: Date?
  public var state: State
  public var outcome: Outcome?
  public var joinedRunID: UUID?
  public var mail: MorningPrepMailResult?
  public var feeds: MorningPrepFeedsResult?
  public var summaries: MorningPrepSummariesResult?
  public var policyResult: GmailPolicyResult?
  public var mailBreakdown: GmailInboxProgress?
  public var feedsBreakdown: MorningPrepWriteBreakdown?
  public var slowStatements: [MorningPrepSlowStatement]?
  public var mailStartedAt: Date?
  public var mailEndedAt: Date?
  public var policiesStartedAt: Date?
  public var policiesEndedAt: Date?
  public var feedsStartedAt: Date?
  public var feedsEndedAt: Date?
  public var summariesStartedAt: Date?
  public var summariesEndedAt: Date?

  public init(
    id: UUID = UUID(), trigger: MorningPrepTrigger, startedAt: Date,
    endedAt: Date? = nil, state: State = .running, outcome: Outcome? = nil, joinedRunID: UUID? = nil,
    mail: MorningPrepMailResult? = nil, feeds: MorningPrepFeedsResult? = nil,
    summaries: MorningPrepSummariesResult? = nil, mailBreakdown: GmailInboxProgress? = nil,
    feedsBreakdown: MorningPrepWriteBreakdown? = nil, slowStatements: [MorningPrepSlowStatement]? = nil,
    mailStartedAt: Date? = nil, mailEndedAt: Date? = nil,
    policiesStartedAt: Date? = nil, policiesEndedAt: Date? = nil,
    feedsStartedAt: Date? = nil, feedsEndedAt: Date? = nil,
    summariesStartedAt: Date? = nil, summariesEndedAt: Date? = nil
  ) {
    self.id = id
    self.trigger = trigger
    self.startedAt = startedAt
    self.endedAt = endedAt
    self.state = state
    self.outcome = outcome
    self.joinedRunID = joinedRunID
    self.mail = mail
    self.feeds = feeds
    self.summaries = summaries
    self.mailBreakdown = mailBreakdown
    self.feedsBreakdown = feedsBreakdown
    self.slowStatements = slowStatements
    self.mailStartedAt = mailStartedAt
    self.mailEndedAt = mailEndedAt
    self.policiesStartedAt = policiesStartedAt
    self.policiesEndedAt = policiesEndedAt
    self.feedsStartedAt = feedsStartedAt
    self.feedsEndedAt = feedsEndedAt
    self.summariesStartedAt = summariesStartedAt
    self.summariesEndedAt = summariesEndedAt
  }

}

public struct MorningPrepDay: Codable, Equatable, Sendable {
  public let day: String
  public let timeZoneID: String
  public let firstOpenAt: Date

  public init(day: String, timeZoneID: String, firstOpenAt: Date) {
    self.day = day
    self.timeZoneID = timeZoneID
    self.firstOpenAt = firstOpenAt
  }
}

public struct MorningPrepClient: Sendable {
  public var isWaitingForDownload: @Sendable () async -> Bool
  public var lastMailSync: @Sendable () async throws -> Date?
  public var syncMail: @Sendable () async throws -> Int
  public var syncMailWithProgress: (@Sendable (GmailInboxProgressReporter) async throws -> Int)?
  public var applyPoliciesWithResult: (@Sendable () async -> GmailPolicyResult?)?
  public var applyPolicies: @Sendable () async -> Void
  public var lastFeedPoll: @Sendable () async throws -> Date?
  public var pollFeeds: @Sendable (_ maximumConcurrent: Int, _ totalTimeout: Duration) async -> (succeeded: Int, attempted: Int)
  public var pollFeedsWithProgress: (@Sendable (_ maximumConcurrent: Int, _ totalTimeout: Duration,
    _ progress: MorningPrepWriteProgressReporter) async -> (succeeded: Int, attempted: Int))?
  public var processOffers: @Sendable (_ maximum: Int) async -> (done: Int, waiting: Int)

  public init(
    isWaitingForDownload: @escaping @Sendable () async -> Bool = { false },
    lastMailSync: @escaping @Sendable () async throws -> Date?,
    syncMail: @escaping @Sendable () async throws -> Int,
    syncMailWithProgress: (@Sendable (GmailInboxProgressReporter) async throws -> Int)? = nil,
    applyPolicies: @escaping @Sendable () async -> Void = {},
    applyPoliciesWithResult: (@Sendable () async -> GmailPolicyResult?)? = nil,
    lastFeedPoll: @escaping @Sendable () async throws -> Date?,
    pollFeeds: @escaping @Sendable (Int, Duration) async -> (succeeded: Int, attempted: Int),
    pollFeedsWithProgress: (@Sendable (Int, Duration, MorningPrepWriteProgressReporter) async -> (succeeded: Int, attempted: Int))? = nil,
    processOffers: @escaping @Sendable (Int) async -> (done: Int, waiting: Int)
  ) {
    self.isWaitingForDownload = isWaitingForDownload
    self.lastMailSync = lastMailSync
    self.syncMail = syncMail
    self.syncMailWithProgress = syncMailWithProgress
    self.applyPoliciesWithResult = applyPoliciesWithResult
    self.applyPolicies = applyPolicies
    self.lastFeedPoll = lastFeedPoll
    self.pollFeeds = pollFeeds
    self.pollFeedsWithProgress = pollFeedsWithProgress
    self.processOffers = processOffers
  }
}

public struct MorningPrepWriteProgressReporter: Sendable {
  private let report: @MainActor @Sendable (MorningPrepWriteBreakdown) -> Void
  public init(report: @escaping @MainActor @Sendable (MorningPrepWriteBreakdown) -> Void) { self.report = report }
  public func callAsFunction(_ value: MorningPrepWriteBreakdown) async { await report(value) }
}

public struct GmailInboxProgressReporter: Sendable {
  private let report: @MainActor @Sendable (GmailInboxProgress) -> Void

  public init(report: @escaping @MainActor @Sendable (GmailInboxProgress) -> Void) {
    self.report = report
  }

  public func callAsFunction(_ progress: GmailInboxProgress) async {
    await report(progress)
  }
}
public enum MorningPrepAuthorizationError: Error { case notAuthorized }
