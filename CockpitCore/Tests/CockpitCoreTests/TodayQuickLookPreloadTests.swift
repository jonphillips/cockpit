@testable import CockpitCore
import Foundation
import Testing

struct TodayQuickLookPreloadTests {
  @Test func waitsForTheVisiblePageAndRefillsForTheNextCandidate() {
    let next = UUID(81_001)
    let following = UUID(81_002)
    var lifecycle = TodayQuickLookPreloadLifecycle()
    let waiting = lifecycle.update(next, visiblePageFinished: false)
    let loading = lifecycle.update(next, visiblePageFinished: true)
    let unchanged = lifecycle.update(next, visiblePageFinished: true)
    #expect(waiting == .keep)
    #expect(loading == .load(next))
    #expect(unchanged == .keep)
    let request = QuickLookHTMLRequest(rawHTML: "Mail", adjustmentStep: 0)
    let early = lifecycle.trade(
      id: next, request: request, loadedID: next, loadedRequest: request, finished: false)
    let traded = lifecycle.trade(
      id: next, request: request, loadedID: next, loadedRequest: request, finished: true)
    #expect(!early)
    #expect(traded)
    #expect(!lifecycle.isCurrent(next))
    let waitingForPage = lifecycle.update(following, visiblePageFinished: false)
    let refill = lifecycle.update(following, visiblePageFinished: true)
    #expect(waitingForPage == .keep)
    #expect(refill == .load(following))
    lifecycle.discard()
    #expect(!lifecycle.isCurrent(following))
    let afterWarning = lifecycle.update(following, visiblePageFinished: true)
    let cleared = lifecycle.update(nil, visiblePageFinished: true)
    #expect(afterWarning == .load(following))
    #expect(cleared == .clear)
  }

  @Test func tradesOnlyTheFinishedMatchingRequest() {
    let id = UUID(81_003)
    let request = QuickLookHTMLRequest(rawHTML: "<p>Mail</p>", adjustmentStep: 1)
    func canTrade(_ target: UUID, _ requested: QuickLookHTMLRequest, finished: Bool) -> Bool {
      TodayQuickLookPreload.canTrade(
        loadedID: id, loadedRequest: request, finished: finished, id: target, request: requested)
    }
    #expect(canTrade(id, request, finished: true))
    #expect(!canTrade(id, request, finished: false))
    #expect(!canTrade(UUID(81_004), request, finished: true))
    #expect(!canTrade(id, .init(rawHTML: request.rawHTML, adjustmentStep: 2), finished: true))
    #expect(!canTrade(id, .init(rawHTML: "Changed", adjustmentStep: 1), finished: true))
  }

  @Test func removesOnlyLazyLoadingFromImages() {
    let result = TodayOriginalHTML.sanitizedForWebView("""
      <html><body><img src="https://design.example/a.png" alt="Cover" loading="lazy" width="400">
      <img src="https://design.example/b.png" loading="eager" decoding="async"></body></html>
      """, knownTrackerDomains: [])
    #expect(!result.html.contains("loading=\"lazy\""))
    #expect(result.html.contains("src=\"https://design.example/a.png\""))
    #expect(result.html.contains("alt=\"Cover\""))
    #expect(result.html.contains("width=\"400\""))
    #expect(result.html.contains("loading=\"eager\""))
    #expect(result.html.contains("decoding=\"async\""))
  }
}
