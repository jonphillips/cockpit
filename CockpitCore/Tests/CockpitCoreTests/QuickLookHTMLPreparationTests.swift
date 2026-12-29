@testable import CockpitCore
import Foundation
import Synchronization
import Testing

@MainActor
struct QuickLookHTMLPreparationTests {
  @Test func preparesOnceOffMainAndDropsStaleResults() async {
    let calls = Mutex<[Int]>([])
    let started = DispatchSemaphore(value: 0)
    let resume = DispatchSemaphore(value: 0)
    let preparation = QuickLookHTMLPreparation { request in
      #expect(!Thread.isMainThread)
      calls.withLock { $0.append(request.adjustmentStep) }
      if request.adjustmentStep == 0 {
        started.signal()
        resume.wait()
      }
      return TodayOriginalHTML.sanitizedForWebView(request.rawHTML, adjustmentStep: request.adjustmentStep)
    }
    let first = QuickLookHTMLRequest(rawHTML: "<p>First</p>", adjustmentStep: 0)
    let next = QuickLookHTMLRequest(rawHTML: "<p>First</p>", adjustmentStep: 1)
    let pending = Task { await preparation.prepare(first) }
    await Task.detached { waitForSignal(started) }.value
    #expect(await preparation.prepare(first) == nil)
    #expect(await preparation.prepare(next) != nil)
    resume.signal()
    #expect(await pending.value == nil)
    #expect(await preparation.prepare(next) == nil)
    #expect(calls.withLock { $0 } == [0, 1])
  }

  @Test func readerJoiningAPendingTapStillLoadsWhenTheTapsReadFails() async {
    struct ReadFailure: Error {}
    let id = UUID(1)
    let request = QuickLookHTMLRequest(rawHTML: "<p>Held</p>", adjustmentStep: 1)
    let loader = QuickLookTapLoader { _ in throw ReadFailure() }
    var received: [QuickLookHTMLRequest?] = []
    let tap = loader.start(id: id) { received.append($0) }
    #expect(!loader.join(id: UUID(2), with: request))
    #expect(loader.join(id: id, with: request))
    await tap.value
    #expect(received == [request])
    #expect(!loader.join(id: id, with: request))
  }
}

private func waitForSignal(_ semaphore: DispatchSemaphore) { semaphore.wait() }
