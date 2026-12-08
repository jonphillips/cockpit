@testable import CockpitCore
import Foundation
import Testing

@Suite("Today quick look navigation")
struct TodayQuickLookNavigationTests {
  @Test("moves below, falls back above, and closes when the section is empty")
  func neighbours() {
    let first = UUID(91_001)
    let middle = UUID(91_002)
    let last = UUID(91_003)
    let section = [first, middle, last]

    #expect(TodayQuickLookNavigation.nextID(after: middle, in: section, stillVisible: [first, last]) == last)
    #expect(TodayQuickLookNavigation.nextID(after: last, in: section, stillVisible: [first, middle]) == middle)
    #expect(TodayQuickLookNavigation.nextID(after: first, in: [first], stillVisible: []) == nil)
    #expect(TodayQuickLookNavigation.nextID(after: UUID(), in: section, stillVisible: [first, middle, last]) == nil)
  }

  @Test("uses the displayed Opinion order")
  func opinionOrder() {
    let newest = UUID(91_011)
    let older = UUID(91_012)
    let oldest = UUID(91_013)

    #expect(
      TodayQuickLookNavigation.nextID(
        after: older,
        in: [newest, older, oldest],
        stillVisible: [newest, oldest]
      ) == oldest
    )
  }

  @Test("the session stays after a non-removing action and advances or closes from Today state")
  func sessionDecision() {
    let first = UUID(91_021)
    let middle = UUID(91_022)
    let last = UUID(91_023)
    let section = [first, middle, last]

    #expect(
      TodayQuickLookNavigation.decision(
        for: middle,
        remainsInSection: true,
        originalSection: section,
        stillVisible: [first, last]
      ) == .stay
    )
    #expect(
      TodayQuickLookNavigation.decision(
        for: middle,
        remainsInSection: false,
        originalSection: section,
        stillVisible: [first, last]
      ) == .advance(last)
    )
    #expect(
      TodayQuickLookNavigation.decision(
        for: last,
        remainsInSection: false,
        originalSection: section,
        stillVisible: [first, middle]
      ) == .advance(middle)
    )
    #expect(
      TodayQuickLookNavigation.decision(
        for: first,
        remainsInSection: false,
        originalSection: [first],
        stillVisible: []
      ) == .close
    )
  }
}
