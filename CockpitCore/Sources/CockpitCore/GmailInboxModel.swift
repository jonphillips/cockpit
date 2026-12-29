import Foundation
import Synchronization

public enum GmailInboxCategory: String, Codable, Equatable, Sendable {
  case primary
  case promotions
}

/// A read-only snapshot of Gmail's current Inbox. The client is injected so persistence and
/// normalization are deterministic in tests; the live constructor issues GET requests only.
public struct GmailInboxClient: Sendable {
  public var currentInbox: @Sendable () async throws -> GmailInboxSnapshot
  /// Fetches only messages that changed since the persisted Gmail history cursor. The account is
  /// supplied so the live transport can reject an accidental account switch before any writes.
  public var inboxChanges: @Sendable (
    _ accountID: String, _ startHistoryID: String, _ promotionsSince: Date
  ) async throws -> GmailInboxSnapshot
  public var inboxChangeSet: @Sendable (
    _ accountID: String, _ startHistoryID: String, _ promotionsSince: Date
  ) async throws -> GmailInboxChangeSet
  public var inboxResync: @Sendable (_ accountID: String, _ promotionsSince: Date) async throws -> GmailInboxChangeSet
  public var readMessage: @Sendable (_ id: String, _ category: GmailInboxCategory) async throws -> GmailInboxMessage
  public var readLabels: @Sendable (_ id: String) async throws -> GmailInboxLabels
  /// Refreshes labels for existing Gmail messages, using minimal bounded reads in the live client.
  public var refreshUnreadStates: (@Sendable ([String]) async throws -> [String: Bool])?

  public init(
    currentInbox: @escaping @Sendable () async throws -> GmailInboxSnapshot,
    inboxChanges: (@Sendable (
      _ accountID: String, _ startHistoryID: String, _ promotionsSince: Date
    ) async throws -> GmailInboxSnapshot)? = nil,
    inboxChangeSet: (@Sendable (
      _ accountID: String, _ startHistoryID: String, _ promotionsSince: Date
    ) async throws -> GmailInboxChangeSet)? = nil,
    inboxResync: (@Sendable (_ accountID: String, _ promotionsSince: Date) async throws -> GmailInboxChangeSet)? = nil,
    readMessage: (@Sendable (_ id: String, _ category: GmailInboxCategory) async throws -> GmailInboxMessage)? = nil,
    readLabels: (@Sendable (_ id: String) async throws -> GmailInboxLabels)? = nil,
    refreshUnreadStates: (@Sendable ([String]) async throws -> [String: Bool])? = nil
  ) {
    self.currentInbox = currentInbox
    // Keeping this fallback makes existing read-only callers deterministic while a dedicated
    // delta closure is introduced. The live client always supplies the real history endpoint.
    let snapshotCache = Mutex<[String: GmailInboxMessage]>([:])
    let changesReader = inboxChanges ?? { @Sendable _, _, _ in try await currentInbox() }
    self.inboxChanges = changesReader
    self.inboxChangeSet = inboxChangeSet ?? { @Sendable accountID, historyID, promotionsSince in
      let snapshot = try await changesReader(accountID, historyID, promotionsSince)
      snapshotCache.withLock {
        $0 = Dictionary(snapshot.messages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
      }
      return GmailInboxChangeSet(snapshot: snapshot)
    }
    self.inboxResync = inboxResync ?? { @Sendable accountID, _ in
      let snapshot = try await currentInbox()
      guard GmailInboxIngestor.canonicalAccountID(snapshot.accountID)
        == GmailInboxIngestor.canonicalAccountID(accountID) else { throw GmailInboxError.accountChanged }
      return GmailInboxChangeSet(snapshot: snapshot)
    }
    self.readMessage = readMessage ?? { id, category in
      guard let message = snapshotCache.withLock({ $0[id] }) else {
        throw GmailInboxClientError.unsupportedIncrementalRead
      }
      return GmailInboxMessage(
        id: message.id, threadID: message.threadID, headers: message.headers,
        bodyHTML: message.bodyHTML, bodyPlainText: message.bodyPlainText,
        labelIDs: message.labelIDs, inboxCategory: category, internalDate: message.internalDate)
    }
    self.readLabels = readLabels ?? { id in
      guard let message = snapshotCache.withLock({ $0[id] }) else {
        throw GmailInboxClientError.unsupportedIncrementalRead
      }
      return GmailInboxLabels(isUnread: message.labelIDs.contains("UNREAD"), isInInbox: message.labelIDs.contains("INBOX"))
    }
    self.refreshUnreadStates = refreshUnreadStates
  }

  public static func live(accessToken: String) -> Self {
    let api = GmailInboxAPI(accessToken: accessToken)
    return Self(
      currentInbox: { try await api.currentInbox() },
      inboxChanges: { accountID, historyID, promotionsSince in
        try await api.inboxChanges(accountID: accountID, since: historyID, promotionsSince: promotionsSince)
      },
      inboxChangeSet: { accountID, historyID, promotionsSince in
        try await api.inboxChangeSet(accountID: accountID, since: historyID, promotionsSince: promotionsSince)
      },
      inboxResync: { accountID, promotionsSince in
        try await api.inboxResync(accountID: accountID, promotionsSince: promotionsSince)
      },
      readMessage: { id, category in try await api.message(id: id, category: category) },
      readLabels: { id in try await api.messageLabels(id: id) },
      refreshUnreadStates: { try await api.unreadStates(messageIDs: $0) }
    )
  }
}

public enum GmailInboxClientError: Error { case unsupportedIncrementalRead }

public struct GmailInboxLabels: Equatable, Sendable {
  public let isUnread: Bool
  public let isInInbox: Bool
  public init(isUnread: Bool, isInInbox: Bool = true) { self.isUnread = isUnread; self.isInInbox = isInInbox }
}

public struct GmailInboxChange: Equatable, Sendable {
  public let id: String
  public let category: GmailInboxCategory
  public init(id: String, category: GmailInboxCategory) { self.id = id; self.category = category }
}

public struct GmailInboxChangeSet: Equatable, Sendable {
  public let accountID: String
  public let historyID: String?
  public let pageCount: Int
  public let changes: [GmailInboxChange]
  public let failures: [GmailInboxMessageFailure]
  public let departedMessageIDs: [String]
  public let unlistedMessageIDs: [String]

  public init(accountID: String, historyID: String?, pageCount: Int, changes: [GmailInboxChange],
              failures: [GmailInboxMessageFailure] = [], departedMessageIDs: [String] = [], unlistedMessageIDs: [String] = []) {
    self.accountID = accountID
    self.historyID = historyID
    self.pageCount = pageCount
    self.changes = changes
    self.failures = failures
    self.departedMessageIDs = departedMessageIDs
    self.unlistedMessageIDs = unlistedMessageIDs
  }

  init(snapshot: GmailInboxSnapshot) {
    self.init(accountID: snapshot.accountID, historyID: snapshot.historyID, pageCount: snapshot.pageCount,
              changes: snapshot.messages.map { GmailInboxChange(id: $0.id, category: $0.inboxCategory) },
              failures: snapshot.failures, departedMessageIDs: snapshot.departedMessageIDs)
  }
}

public struct GmailInboxProgress: Codable, Equatable, Sendable {
  public var changesSeen: Int = 0
  public var fullReads: Int = 0
  public var labelsOnlyReads: Int = 0
  public var messagesWritten: Int = 0
  public var failures: Int = 0
  public var listingSeconds: Double = 0
  public var readingSeconds: Double = 0
  public var writingSeconds: Double = 0
  public var resyncedAfterExpiredCursor: Bool? = nil
  public var writeBreakdown: MorningPrepWriteBreakdown? = nil

  public var mailDetailDescription: String {
    (resyncedAfterExpiredCursor == true ? "History expired · resynced · " : "") +
      "\(changesSeen) changes · \(fullReads) new · \(labelsOnlyReads) labels · " +
      "\(failures) failed · list \(Self.seconds(listingSeconds)) · " +
      "read \(Self.seconds(readingSeconds)) · write \(Self.seconds(writingSeconds))"
  }

  public init() {}

  private static func seconds(_ value: Double) -> String { String(format: "%.1f s", max(0, value)) }
}

public struct GmailInboxSnapshot: Equatable, Sendable {
  public let accountID: String
  public let historyID: String?
  public let pageCount: Int
  public let messages: [GmailInboxMessage]
  public let failures: [GmailInboxMessageFailure]
  /// The Gmail message ids that a delta report saw *change* but that are no longer in the Primary
  /// Inbox — archived, trashed, or otherwise moved out of Primary directly in Gmail. The ingestor
  /// reconciles these out of Today so the surface reflects the provider (§Gmail boundary), rather
  /// than growing without bound. A full read carries none: departure is only knowable against a
  /// prior cursor.
  public let departedMessageIDs: [String]

  public init(
    accountID: String,
    historyID: String? = nil,
    pageCount: Int = 1,
    messages: [GmailInboxMessage],
    failures: [GmailInboxMessageFailure] = [],
    departedMessageIDs: [String] = []
  ) {
    self.accountID = accountID
    self.historyID = historyID
    self.pageCount = pageCount
    self.messages = messages
    self.failures = failures
    self.departedMessageIDs = departedMessageIDs
  }
}

/// A per-message read or persistence failure. This report is deliberately not a retry queue: the
/// sync cursor remains unchanged, so Gmail returns the same history range on the next attempt.
public struct GmailInboxMessageFailure: Equatable, Sendable {
  public let messageID: String
  public let description: String

  public init(messageID: String, description: String) {
    self.messageID = messageID
    self.description = description
  }
}

public struct GmailInboxMessage: Equatable, Sendable {
  public let id: String
  public let threadID: String
  public let headers: [GmailInboxHeader]
  public let bodyHTML: String?
  public let bodyPlainText: String?
  public let labelIDs: [String]
  public let inboxCategory: GmailInboxCategory
  public let internalDate: Date?

  public init(
    id: String,
    threadID: String,
    headers: [GmailInboxHeader],
    bodyHTML: String? = nil,
    bodyPlainText: String? = nil,
    labelIDs: [String] = [],
    inboxCategory: GmailInboxCategory = .primary,
    internalDate: Date? = nil
  ) {
    self.id = id
    self.threadID = threadID
    self.headers = headers
    self.bodyHTML = bodyHTML
    self.bodyPlainText = bodyPlainText
    self.labelIDs = labelIDs
    self.inboxCategory = inboxCategory
    self.internalDate = internalDate
  }

  public func header(named name: String) -> String? {
    headers.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
  }

  var normalizedText: String? {
    if let bodyPlainText, !bodyPlainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return HTMLText.normalizedText(from: bodyPlainText)
    }
    return HTMLText.normalizedText(from: bodyHTML)
  }

  var sourceText: String? { bodyHTML ?? bodyPlainText }
}

public struct GmailInboxHeader: Codable, Equatable, Sendable {
  public let name: String
  public let value: String

  public init(name: String, value: String) {
    self.name = name
    self.value = value
  }
}

public struct GmailInboxIngestReport: Equatable, Sendable {
  public let accountID: String
  public let historyID: String?
  public let pageCount: Int
  public let messageCount: Int
  public let contentPieces: [ContentPiece]
  public let failures: [GmailInboxMessageFailure]
  public let progress: GmailInboxProgress

  public init(snapshot: GmailInboxSnapshot, contentPieces: [ContentPiece], progress: GmailInboxProgress = .init()) {
    accountID = snapshot.accountID
    historyID = snapshot.historyID
    pageCount = snapshot.pageCount
    messageCount = max(snapshot.messages.count, progress.fullReads)
    self.contentPieces = contentPieces
    failures = snapshot.failures
    self.progress = progress
  }
}
