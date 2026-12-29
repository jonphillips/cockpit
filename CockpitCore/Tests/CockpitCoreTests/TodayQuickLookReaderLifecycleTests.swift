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
    let closed = reader.close()
    let pending = reader.open(first)
    let closedPending = reader.close()
    reader.show(first, token: pending)
    #expect(!closed && closedPending)
    #expect(reader.displayID == nil)
    #expect(reader.openingID == nil)
  }
}
