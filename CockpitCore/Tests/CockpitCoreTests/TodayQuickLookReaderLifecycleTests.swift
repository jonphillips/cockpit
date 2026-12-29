@testable import CockpitCore
import Foundation
import Testing

struct TodayQuickLookReaderLifecycleTests {
  @Test func stopsRepeatedActiveTerminationsAndResetsForEachOpening() {
    let first = UUID(82_001)
    let second = UUID(82_002)
    var recovery = EmailPageRecovery()
    recovery.start(first)
    let background = recovery.terminated(first, appActive: false)
    let initial = recovery.terminated(first, appActive: true)
    let backgroundAgain = recovery.terminated(first, appActive: false)
    let repeated = recovery.terminated(first, appActive: true)
    let next = recovery.terminated(second, appActive: true)
    recovery.start(first)
    let reopened = recovery.terminated(first, appActive: true)
    recovery.start(first)
    let reopenedAgain = recovery.terminated(first, appActive: true)
    #expect(background == .reload && backgroundAgain == .reload)
    #expect(initial == .reload && repeated == .stop)
    #expect(next == .reload && reopened == .reload && reopenedAgain == .reload)
  }

  @Test func leavingRequiresAnAppearedReaderAndCountsOnce() {
    let first = UUID(82_003)
    let second = UUID(82_004)
    var reader = TodayQuickLookReaderLifecycle()
    let opening = reader.open(first)
    let loadingLeave = reader.takeLeave(first)
    reader.show(first, token: opening)
    let hiddenLeave = reader.takeLeave(first)
    reader.readerAppeared(first)
    let appearedLeave = reader.takeLeave(first)
    let repeatedLeave = reader.takeLeave(first)
    reader.readerAppeared(second)
    reader.clearOpened()
    let clearedLeave = reader.takeLeave(second)
    #expect(!loadingLeave && !hiddenLeave && appearedLeave && !repeatedLeave && !clearedLeave)
  }

  @Test func latestOpeningWinsAndClosingInvalidatesPendingWork() {
    let first = UUID(82_005)
    let second = UUID(82_006)
    var reader = TodayQuickLookReaderLifecycle()
    let old = reader.open(first)
    let latest = reader.open(second)
    reader.show(first, token: old)
    #expect(reader.displayID == nil)
    #expect(reader.openingID == second)
    reader.show(second, token: latest)
    #expect(reader.displayID == second)
    var preload = TodayQuickLookPreloadLifecycle()
    let closed = reader.close(preload: &preload)
    let pending = reader.open(first)
    let closedPending = reader.close(preload: &preload)
    reader.show(first, token: pending)
    #expect(!closed && closedPending)
    #expect(reader.displayID == nil)
    #expect(reader.openingID == nil)
  }
  @Test func pendingOpeningsCannotTradeOrPreloadAndClosingDiscardsTheSpare() {
    let first = UUID(82_007)
    let second = UUID(82_008)
    let request = QuickLookHTMLRequest(rawHTML: "Mail", adjustmentStep: 0)
    var reader = TodayQuickLookReaderLifecycle()
    var preload = TodayQuickLookPreloadLifecycle()
    _ = preload.update(first, visiblePageFinished: true)
    let old = reader.open(first)
    let latest = reader.open(second)
    let mayPreload = reader.canUpdatePreload()
    let obsolete = reader.completeOpening(
      first, token: old, request: request, loadedID: first, loadedRequest: request,
      finished: true, preload: &preload)
    #expect(!mayPreload && obsolete == .obsolete)
    #expect(preload.isCurrent(first))
    let needsVisible = reader.completeOpening(
      second, token: latest, request: request, loadedID: first, loadedRequest: request,
      finished: true, preload: &preload)
    #expect(needsVisible == .loadVisible)
    #expect(!preload.isCurrent(first))
    #expect(reader.canUpdatePreload())

    _ = preload.update(first, visiblePageFinished: true)
    let opening = reader.open(first)
    let traded = reader.completeOpening(
      first, token: opening, request: request, loadedID: first, loadedRequest: request,
      finished: true, preload: &preload)
    #expect(traded == .trade)
    #expect(!preload.isCurrent(first))

    _ = preload.update(second, visiblePageFinished: true)
    let pending = reader.open(second)
    let discard = reader.close(preload: &preload)
    let late = reader.completeOpening(
      second, token: pending, request: request, loadedID: second, loadedRequest: request,
      finished: true, preload: &preload)
    let leave = reader.takeLeave(second)
    #expect(discard && late == .obsolete && !leave)
    #expect(!preload.isCurrent(second))
  }

  @Test func sameEmailRequiresMatchingSizeAndFinishedPage() {
    let id = UUID(82_009)
    let request = QuickLookHTMLRequest(rawHTML: "Mail", adjustmentStep: 1)
    let oldSize = QuickLookHTMLRequest(rawHTML: "Mail", adjustmentStep: 0)
    var reader = TodayQuickLookReaderLifecycle()
    var preload = TodayQuickLookPreloadLifecycle()
    let first = reader.open(id)
    let wrongSize = reader.completeOpening(
      id, token: first, request: request, loadedID: id, loadedRequest: oldSize,
      finished: true, preload: &preload)
    let second = reader.open(id)
    let unfinished = reader.completeOpening(
      id, token: second, request: request, loadedID: id, loadedRequest: request,
      finished: false, preload: &preload)
    #expect(wrongSize == .loadVisible && unfinished == .loadVisible)
  }

}
