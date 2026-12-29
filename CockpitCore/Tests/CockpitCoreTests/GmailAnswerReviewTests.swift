@testable import CockpitCore
import Dependencies
import DependenciesTestSupport
import Foundation
import SQLiteData
import Synchronization
import Testing

@Suite(.serialized, .dependencies {
  $0.uuid = UUIDGenerator { UUID() }
  $0.date.now = t0
})
struct GmailAnswerReviewTests {
  /// iOS can suspend a batch for an hour. What it sends on resuming is new, so a sync must not expire it.
  @Test @MainActor func aResumedBatchStampsEachAttemptWhenItIsMade() async throws {
    let device = try HuntDevice()
    var ids: [ContentPiece.ID] = []
    for n in 0...GmailDispositionQueue.maxConcurrentDispositions { ids.append(try await device.seedMailbox("m\(n)")) }
    let clock = Mutex(t0)
    var client = HuntCalls().client
    client.trash = { _ in clock.withLock { $0 = t0.addingTimeInterval(3600) } }
    let queue = withDependencies {
      $0.defaultDatabase = device.database
      $0.gmailDispositionClient = client
    } operation: { GmailDispositionQueue() }
    // The suite's fixed date would win over one captured by the queue, so the clock wraps the submit.
    let submitted = withDependencies {
      $0.date = DateGenerator { clock.withLock { $0 } }
    } operation: { queue.submit(.trash, contentPieceIDs: ids) }
    let batch = try #require(submitted)
    await queue.waitForSettlement(batch)
    let last = try #require(ids.last)
    let entry = try await device.database.read {
      try GmailDispositionOperations.activeDisposition(forContentPieceID: last, in: $0)
    }
    #expect(entry?.appliedAt == t0.addingTimeInterval(3600))
  }

  /// Settling another batch prunes the list while Gmail is still answering an Undo.
  @Test @MainActor func anUndoLeavesOtherBatchesAlone() async throws {
    let device = try HuntDevice()
    let first = try await device.seedMailbox("one")
    let offer = try await device.seedMailbox("two")
    let second = try await device.seedMailbox("three")
    let (started, startedContinuation) = AsyncStream.makeStream(of: Void.self)
    let (released, releasedContinuation) = AsyncStream.makeStream(of: Void.self)
    var client = HuntCalls().client
    client.untrash = { _ in
      startedContinuation.yield()
      for await _ in released { break }
    }
    let queue = withDependencies {
      $0.defaultDatabase = device.database
      $0.gmailDispositionClient = client
    } operation: { GmailDispositionQueue() }
    await queue.waitForSettlement(try #require(queue.submit(.archive, contentPieceIDs: [first])))
    let offers = try #require(queue.submit(.trash, contentPieceIDs: [offer], origin: .offerReview(.offers)))
    await queue.waitForSettlement(offers)
    let undo = Task { await queue.undo(offers) }
    for await _ in started { break }
    let row = try #require(queue.submit(.archive, contentPieceIDs: [second]))
    await queue.waitForSettlement(row)
    releasedContinuation.yield()
    await undo.value
    #expect(queue.batches.map(\.id) == [row])
    #expect(queue.batches.first?.applied.count == 1)
  }

  /// Once the attempt is gone, the message never left the Inbox and there's nothing to restore.
  @Test @MainActor func undoingATrashThatNeverLandedJustClearsIt() async throws {
    let device = try HuntDevice()
    let mail = try await device.seedMailbox("one")
    var client = HuntCalls().client
    client.trash = { _ in throw URLError(.timedOut) }
    let queue = withDependencies {
      $0.defaultDatabase = device.database
      $0.gmailDispositionClient = client
    } operation: { GmailDispositionQueue() }
    let batch = try #require(queue.submit(.trash, contentPieceIDs: [mail]))
    await queue.waitForSettlement(batch)
    queue.clearAlert()
    try await device.database.write { try GmailDispositionAttempt.delete().execute($0) }
    await queue.undo(batch)
    #expect(queue.batches.isEmpty)
    #expect(queue.alert == nil)
  }

  @Test @MainActor func aReplyFoundInSentIsSentAndArchived() async throws {
    let device = try HuntDevice()
    let mail = try await device.seedMailbox("one")
    let reads = Mutex(0)
    let archives = Mutex(0)
    let model = withDependencies {
      $0.defaultDatabase = device.database
      $0.gmailReplyClient = GmailReplyClient(
        replyHeaders: { _ in
          GmailReplyHeaders(
            from: "pat@example.com", replyTo: nil, subject: "Hi", messageID: "<1@example.com>", references: nil)
        },
        sentMessageIDs: { _ in reads.withLock { $0 += 1; return $0 } == 1 ? ["old"] : ["old", "new"] },
        send: { _, _ in throw URLError(.networkConnectionLost) })
    } operation: { ReaderReplyModel(contentPieceID: mail) }
    await model.load()
    model.body = "Yes"
    await model.send(thenArchive: true) { archives.withLock { $0 += 1 } }
    #expect(model.phase == .sent)
    #expect(archives.withLock { $0 } == 1)
  }

  @Test func aBusyGmailStillGetsTheFullBackOff() async throws {
    try await GmailStub.replying([.status(503), .status(503), .status(503), .status(200)]) {
      try await GmailDispositionAPI(accessToken: "token").trash(messageID: GmailStub.messageID)
    }
    #expect(GmailStub.requests == 4)
  }

  @Test func aLostAnswerStaysUncertainWhateverTheRetrySays() async throws {
    await #expect(throws: GmailUncertainFailure.self) {
      try await GmailStub.replying([.lost, .status(429), .status(404)]) {
        try await GmailDispositionAPI(accessToken: "token").trash(messageID: GmailStub.messageID)
      }
    }
    #expect(GmailStub.requests == 3)
  }

  @Test func aSecondLostAnswerIsNotRetried() async throws {
    await #expect(throws: GmailUncertainFailure.self) {
      try await GmailStub.replying([.lost, .lost, .status(200)]) {
        try await GmailDispositionAPI(accessToken: "token").trash(messageID: GmailStub.messageID)
      }
    }
    #expect(GmailStub.requests == 2)
  }
}

/// Answers `GmailDispositionAPI`'s requests for one made-up message, so nothing reaches the network.
private final class GmailStub: URLProtocol {
  enum Reply { case status(Int), lost }
  static let messageID = "review-stub"
  private static let state = Mutex<(replies: [Reply], requests: Int)>(([], 0))
  static var requests: Int { state.withLock { $0.requests } }

  static func replying(_ replies: [Reply], to work: () async throws -> Void) async throws {
    state.withLock { $0 = (replies, 0) }
    URLProtocol.registerClass(GmailStub.self)
    defer { URLProtocol.unregisterClass(GmailStub.self) }
    try await work()
  }

  override class func canInit(with request: URLRequest) -> Bool {
    request.url?.path.contains(messageID) == true
  }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    let reply = Self.state.withLock { state in
      state.requests += 1
      return state.replies.isEmpty ? Reply.lost : state.replies.removeFirst()
    }
    switch reply {
    case .lost: client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
    case let .status(status):
      let response = HTTPURLResponse(
        url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Retry-After": "0"])!
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(self, didLoad: Data("{}".utf8))
      client?.urlProtocolDidFinishLoading(self)
    }
  }
  override func stopLoading() {}
}
