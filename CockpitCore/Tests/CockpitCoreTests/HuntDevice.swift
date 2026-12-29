import CloudKit
@testable import CockpitCore
import Dependencies
import DependenciesTestSupport
import Foundation
import GRDB
import LLMClientKit
@testable import SQLiteData
import Synchronization
import Testing

let t0 = Date(timeIntervalSince1970: 1_700_000_000)
let day: TimeInterval = 86_400
func piece(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0001-%012d", n))! }
func stream(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0002-%012d", n))! }

/// Admits every candidate, or only `admit`, and answers both judgment passes.
func huntStub(
  admit: Set<UUID>? = nil, onPrompt: @escaping @Sendable (String) -> Void = { _ in }
) -> StubModelClient {
  StubModelClient { request in
    let prompt = request.messages.last?.text ?? ""
    onPrompt(prompt)
    let regex = try! NSRegularExpression(pattern: "[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}")
    var ids: [UUID] = []
    for match in regex.matches(in: prompt, range: NSRange(prompt.startIndex..., in: prompt)) {
      let id = UUID(uuidString: String(prompt[Range(match.range, in: prompt)!]))!
      if !ids.contains(id) { ids.append(id) }
    }
    let judgments = ids.map { id in
      """
      {"contentPieceID":"\(id.uuidString)","admit":\(admit?.contains(id) ?? true),"isSubstantivePrimary":true,\
      "section":"forYou","rank":1,"rationale":"why","subjects":["a","b","c"],"summary":"s","finds":[]}
      """
    }
    return ModelResponse(
      text: "{\"judgments\":[\(judgments.joined(separator: ","))]}",
      usage: ModelUsage(inputTokens: 1, outputTokens: 1))
  }
}

final class HuntCalls: Sendable {
  private let calls = Mutex<[String]>([])
  var all: [String] { calls.withLock { $0 } }
  func add(_ call: String) { calls.withLock { $0.append(call) } }
  var client: GmailDispositionClient {
    GmailDispositionClient(
      archive: { self.add("archive:\($0)") }, trash: { self.add("trash:\($0)") },
      reAddInbox: { self.add("reAddInbox:\($0)") }, untrash: { self.add("untrash:\($0)") })
  }
}

/// The mock gives each engine its own server and hands each deletion out once. This shares one server and
/// keeps every device's undelivered deletions.
final class HuntCloud: Sendable {
  private struct Storage {
    var server: MockCloudDatabase.State?
    var deletions: [ObjectIdentifier: [(CKRecord.ID, CKRecord.RecordType)]] = [:]
  }
  private let storage = LockIsolated(Storage())

  func join(_ device: ObjectIdentifier) { storage.withValue { $0.deletions[device] = [] } }

  func load(into cloud: MockCloudDatabase, for device: ObjectIdentifier) {
    storage.withValue { storage in
      guard var server = storage.server else { return }
      server.deletedRecords = storage.deletions[device] ?? []
      let loaded = server
      cloud.state.withValue { $0 = loaded }
    }
  }

  func store(from cloud: MockCloudDatabase, by device: ObjectIdentifier) {
    let state = cloud.state.withValue { $0 }
    storage.withValue { storage in
      let known = Set((storage.deletions[device] ?? []).map(\.0))
      let new = state.deletedRecords.filter { !known.contains($0.0) }
      for other in storage.deletions.keys where other != device { storage.deletions[other]?.append(contentsOf: new) }
      storage.server = state
      storage.server?.deletedRecords = []
    }
  }

  func didFetch(_ device: ObjectIdentifier) { storage.withValue { $0.deletions[device] = [] } }
}

final class HuntDevice: Sendable {
  let database: any DatabaseWriter
  let engine: SyncEngine
  /// One iCloud, shared by every device made from the first.
  private let icloud: HuntCloud
  private var id: ObjectIdentifier { ObjectIdentifier(self) }
  var cloud: MockCloudDatabase { engine.private.database }

  init(cloudOf other: HuntDevice? = nil) throws {
    var dependencies = DependencyValues()
    try dependencies.bootstrapDatabase()
    database = dependencies.defaultDatabase
    engine = dependencies.defaultSyncEngine
    icloud = other?.icloud ?? HuntCloud()
    icloud.join(ObjectIdentifier(self))
  }

  func launch() async throws { try await engine.start() }

  func fetch() async throws {
    icloud.load(into: cloud, for: id)
    try await engine.private.fetchChanges(CKSyncEngine.FetchChangesOptions())
    icloud.didFetch(id)
  }

  /// Send, then fetch. One departure from the mock: saving a new record whose ID iCloud already has
  /// answers `serverRecordChanged`, as Yes Chef's hunt harness does, not `serverRejectedRequest`.
  func sync(thenFetch: Bool = true) async throws {
    icloud.load(into: cloud, for: id)
    if !engine.private.state.pendingDatabaseChanges.isEmpty {
      if cloud.state.withValue({ $0.storage.isEmpty }) {
        try await engine.processPendingDatabaseChanges(scope: .private)
      } else {
        let changes = engine.private.state.pendingDatabaseChanges
        engine.private.state.remove(pendingDatabaseChanges: changes)
      }
      icloud.store(from: cloud, by: id)
    }
    var rounds = 0
    while !engine.private.state.pendingRecordZoneChanges.isEmpty, rounds < 5 {
      rounds += 1
      guard try await sendBatch() else { break }
    }
    if thenFetch { try await fetch() }
  }

  @discardableResult
  func sendBatch() async throws -> Bool {
    icloud.load(into: cloud, for: id)
    guard let batch = await engine.nextRecordZoneChangeBatch(syncEngine: engine.private) else { return false }
    var failed: [(record: CKRecord, error: CKError)] = []
    var toSave: [CKRecord] = []
    for record in batch.recordsToSave {
      if record._recordChangeTag == nil, let server = try? cloud.record(for: record.recordID) {
        failed.append((record, CKError(.serverRecordChanged, userInfo: [CKRecordChangedErrorServerRecordKey: server])))
      } else {
        toSave.append(record)
      }
    }
    let results = try cloud.modifyRecords(saving: toSave, deleting: batch.recordIDsToDelete, atomically: false)
    icloud.store(from: cloud, by: id)
    let saved = results.saveResults.values.compactMap { try? $0.get() }
    for record in toSave {
      if case let .failure(error)? = results.saveResults[record.recordID] {
        failed.append((record, try #require(error as? CKError)))
      }
    }
    engine.private.state.remove(pendingRecordZoneChanges: batch.recordIDsToDelete.map { .deleteRecord($0) })
    await engine.handleEvent(
      .sentRecordZoneChanges(
        savedRecords: saved, failedRecordSaves: failed, deletedRecordIDs: batch.recordIDsToDelete,
        failedRecordDeletes: [:]),
      syncEngine: engine.private)
    return true
  }

  func hasCloudRecord(_ id: UUID, _ table: String) -> Bool {
    let recordID = CKRecord.ID(
      recordName: "\(id.uuidString.lowercased()):\(table)", zoneID: engine.defaultZone.zoneID)
    return (try? cloud.record(for: recordID)) != nil
  }

  func metadataCount(_ id: UUID, _ table: String) async throws -> Int {
    try await database.read { db in
      try Int.fetchOne(
        db, sql: "SELECT count(*) FROM sqlitedata_icloud_metadata WHERE recordPrimaryKey = ? AND recordType = ?",
        arguments: [id.uuidString.lowercased(), table]) ?? 0
    }
  }

  /// Holds each insert's transaction open for a moment, as a large plan or a busy device does.
  func slowInserts(into table: String) async throws {
    try await database.write { db in
      db.add(function: GRDB.DatabaseFunction("huntSleep", argumentCount: 0) { _ in
        Thread.sleep(forTimeInterval: 0.4)
        return nil
      })
      try db.execute(sql: """
        CREATE TEMP TRIGGER huntSlow_\(table) AFTER INSERT ON "\(table)" BEGIN SELECT huntSleep(); END
        """)
    }
  }

  /// Starts one send while another write holds the database. The send's own first write queues behind
  /// it, so the caller's next write lands between the send reading its queue and cleaning up after it.
  func startSendBehindAWrite() async -> Task<Void, any Error> {
    let (entered, continuation) = AsyncStream.makeStream(of: Void.self)
    let database = database
    let hold = Task {
      try await database.write { _ in
        continuation.yield()
        continuation.finish()
        Thread.sleep(forTimeInterval: 0.3)
      }
    }
    for await _ in entered { break }
    _ = hold
    let send = Task { _ = try await self.sendBatch() }
    try? await Task.sleep(for: .milliseconds(100))
    return send
  }

  // MARK: Invented content

  func seedFeedPiece(
    _ n: Int, essential: Bool = false, handling: StreamHandling = .following, createdAt: Date = t0
  ) async throws {
    try await database.write { db in
      try CockpitCore.Stream.insert {
        CockpitCore.Stream.Draft(CockpitCore.Stream(
          id: stream(n), name: "Stream \(n)", publisher: "Publisher", transport: .rss,
          locator: "https://example.com/\(n)", handling: handling, isEssential: essential))
      }.execute(db)
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(
          id: piece(n), kind: .article, title: "Piece \(n)", publisher: "Publisher", createdAt: createdAt))
      }.execute(db)
    }
    try await seedArtifact(n)
  }

  func seedArtifact(_ n: Int) async throws {
    try await database.write { db in
      try Artifact.insert {
        Artifact.Draft(Artifact(
          id: UUID(), streamID: stream(n), transport: .rss, acquiredAt: t0, contentPieceID: piece(n)))
      }.execute(db)
      try NormalizedTextOperations.store("An invented body.", for: piece(n), in: db)
    }
  }

  func compose(
    at date: Date, force: Bool = false, admit: Set<UUID>? = nil,
    onPrompt: @escaping @Sendable (String) -> Void = { _ in }
  ) async throws -> EditionComposer.Result {
    let composer = EditionComposer(engine: JudgmentEngine(modelClient: huntStub(admit: admit, onPrompt: onPrompt)))
    return force
      ? try await composer.recompose(now: date, in: database)
      : try await composer.composeIfNeeded(now: date, in: database)
  }

  @discardableResult
  func ingestMail(
    id: String, subject: String, sender: String = "Sender <sender@example.com>"
  ) async throws -> ContentPiece.ID {
    let message = GmailInboxMessage(
      id: id, threadID: "t-\(id)",
      headers: [.init(name: "From", value: sender), .init(name: "Subject", value: subject)],
      bodyHTML: "<p>An invented body.</p>")
    let snapshot = GmailInboxSnapshot(accountID: "someone@example.com", messages: [message])
    let report = try await GmailInboxIngestor(
      client: GmailInboxClient(currentInbox: { snapshot }), now: { t0 }).ingest(into: database)
    return try #require(report.contentPieces.first).id
  }

  func markLoginCode(_ id: ContentPiece.ID) async throws {
    try await database.write { db in
      try ContentPiece.find(id).update {
        $0.emailTreatment = #bind(EmailTreatment.transactional)
        $0.emailTransactionalKind = #bind(EmailTransactionalKind.ephemeral)
      }.execute(db)
    }
  }

  func poll(at date: Date = t0) async throws {
    let source = CockpitCore.Stream(
      id: stream(50), name: "Feed", publisher: "Publisher", transport: .rss, locator: "https://example.com/feed")
    try await database.write { db in
      if try CockpitCore.Stream.find(source.id).fetchOne(db) == nil {
        try CockpitCore.Stream.insert { CockpitCore.Stream.Draft(source) }.execute(db)
      }
    }
    let xml = """
      <rss version="2.0"><channel><title>Feed</title><item><title>One story</title>\
      <link>https://example.com/one</link><guid>one</guid><description>An invented body.</description>\
      </item></channel></rss>
      """
    let client = FeedClient { _ in Data(xml.utf8) }
    _ = try await FeedIngestor(client: client, now: { date }).ingest(stream: source, into: database)
  }

  func onlyPieceID() async throws -> ContentPiece.ID {
    try #require(try await database.read { try ContentPiece.fetchOne($0)?.id })
  }
}

extension HuntDevice {
  static func message(_ id: String) -> GmailInboxMessage {
    GmailInboxMessage(
      id: id, threadID: "t-\(id)",
      headers: [.init(name: "From", value: "Pat <pat@example.com>"), .init(name: "Subject", value: id)],
      bodyPlainText: "An invented body.", labelIDs: ["INBOX"])
  }

  /// One message in Today, with the history cursor at h1.
  func seedMailbox(_ id: String) async throws -> ContentPiece.ID {
    let snapshot = GmailInboxSnapshot(
      accountID: "someone@example.com", historyID: "h1", messages: [Self.message(id)])
    let report = try await GmailInboxIngestor(
      client: GmailInboxClient(currentInbox: { snapshot }), now: { t0 }).ingest(into: database)
    let mail = try #require(report.contentPieces.first).id
    #expect(try await isInToday(mail))
    return mail
  }

  func deltaSync(to historyID: String, departed: [String] = [], changed: [String] = []) async throws {
    let client = GmailInboxClient(
      currentInbox: { throw GmailInboxError.noResponse },
      inboxChangeSet: { account, _, _ in
        GmailInboxChangeSet(
          accountID: account, historyID: historyID, pageCount: 1,
          changes: changed.map { .init(id: $0, category: .primary) }, departedMessageIDs: departed)
      },
      readMessage: { id, _ in Self.message(id) },
      readLabels: { _ in GmailInboxLabels(isUnread: false) })
    _ = try await GmailInboxIngestor(client: client, now: { t0 }).ingest(into: database)
  }

  func isInToday(_ id: ContentPiece.ID) async throws -> Bool {
    try await database.read { try TodayRequest().fetch($0).rows.contains { $0.id == id } }
  }
}
