@testable import CockpitCore
import Dependencies
import DependenciesTestSupport
import Foundation
import Testing

@Suite(.serialized, .dependencies { $0.uuid = UUIDGenerator { UUID() } })
struct GmailLostAnswerTests {
  /// Gmail trashes the message, but the app was suspended and never got the answer.
  @Test @MainActor func aTrashWhoseAnswerIsLostCanStillBeUndone() async throws {
    let device = try HuntDevice()
    let mail = try await device.seedMailbox("m1")
    let calls = HuntCalls()
    var client = calls.client
    client.trash = { id in
      calls.add("trash:\(id)")
      throw URLError(.networkConnectionLost)
    }
    let queue = withDependencies {
      $0.defaultDatabase = device.database
      $0.gmailDispositionClient = client
      $0.date.now = t0
    } operation: { GmailDispositionQueue() }
    let batch = try #require(queue.submit(.trash, contentPieceIDs: [mail]))
    await queue.waitForSettlement(batch)
    #expect(queue.alert != nil)
    _ = try await device.deltaSync(to: "h2", departed: ["m1"])
    #expect(try await !device.isInToday(mail))
    let undoable = try await device.database.read { db in
      try GmailDispositionOperations.activeDisposition(forContentPieceID: mail, in: db)
    }
    #expect(undoable != nil)
  }

  @Test @MainActor func aReplyWhoseAnswerIsLostIsNotSentTwice() async throws {
    let device = try HuntDevice()
    let mail = try await device.seedMailbox("m1")
    let sends = HuntCalls()
    let model = withDependencies {
      $0.defaultDatabase = device.database
      $0.gmailReplyClient = GmailReplyClient(
        replyHeaders: { _ in
          GmailReplyHeaders(
            from: "pat@example.com", replyTo: nil, subject: "Hi", messageID: "<1@example.com>", references: nil)
        },
        send: { _, _ in
          sends.add("send")
          throw URLError(.networkConnectionLost)
        })
    } operation: { ReaderReplyModel(contentPieceID: mail) }
    await model.load()
    model.body = "Yes"
    await model.send(thenArchive: false)
    if model.canSend { await model.send(thenArchive: false) }
    #expect(sends.all.count == 1)
  }

}
