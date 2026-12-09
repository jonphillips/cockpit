@testable import CockpitCore
import CustomDump
import Foundation
import Testing

@Suite("Today reading queue")
struct TodayReadingQueueTests {
  @Test("Opinion alone can switch between the two row orders")
  func roleRowOrder() {
    #expect(ContentRole.allCases.filter(\.isRowOrderSwitchable) == [.opinion])
    for role in ContentRole.allCases {
      #expect(role.rowOrder(opinionChoice: .byNewsletter) == (role == .opinion ? .byNewsletter : .newestFirst))
      #expect(role.rowOrder(opinionChoice: .newestFirst) == .newestFirst)
    }
    #expect(ContentRole.RowOrder.allCases.map(\.displayName) == ["By Date", "By Newsletter"])
  }

  @Test("Process source labels prefer the Stream and otherwise use the sender display name")
  func sourceLabels() {
    let stream = TodayReadingQueueRequest.Row(
      id: UUID(10_030), title: "Article", publisher: "Author <a@example.com>", role: .forYou,
      arrivedAt: .distantPast, streamName: "Stream Name")
    let sender = TodayReadingQueueRequest.Row(
      id: UUID(10_029), title: "Mail", publisher: "\"Jane Example\" <jane@example.com>", role: .forYou,
      arrivedAt: .distantPast)
    #expect(stream.sourceLabel == "Stream Name")
    #expect(sender.sourceLabel == "Jane Example")
  }

  @MainActor
  @Test("selected role follows the selected row and is nil without a selection")
  func selectedRole() {
    let forYou = TodayReadingQueueRequest.Row(
      id: UUID(10_031), title: "For you", publisher: "Person", role: .forYou,
      arrivedAt: .distantPast)
    let wine = TodayReadingQueueRequest.Row(
      id: UUID(10_032), title: "Wine", publisher: "Vinous", role: .wine,
      arrivedAt: .distantPast)
    let sections = [
      TodayReadingQueueModel.Section(role: .forYou, rows: [forYou]),
      TodayReadingQueueModel.Section(role: .wine, rows: [wine]),
    ]
    #expect(TodayReadingQueueModel.selectedRole(for: nil, in: sections) == nil)
    #expect(TodayReadingQueueModel.selectedRole(for: forYou.id, in: sections) == .forYou)
    #expect(TodayReadingQueueModel.selectedRole(for: wine.id, in: sections) == .wine)
    #expect(TodayReadingQueueModel.selectedRole(for: UUID(), in: sections) == nil)
  }

  @MainActor
  @Test("section scroll targets follow the first live row")
  func sectionScrollTargets() {
    let first = TodayReadingQueueRequest.Row(
      id: UUID(10_041), title: "First", publisher: "Publisher", role: .forYou,
      arrivedAt: .distantPast)
    let second = TodayReadingQueueRequest.Row(
      id: UUID(10_042), title: "Second", publisher: "Publisher", role: .forYou,
      arrivedAt: .distantPast)
    let wine = TodayReadingQueueRequest.Row(
      id: UUID(10_043), title: "Wine", publisher: "Vinous", role: .wine,
      arrivedAt: .distantPast)
    let sections = [
      TodayReadingQueueModel.Section(role: .forYou, rows: [first, second]),
      TodayReadingQueueModel.Section(role: .wine, rows: [wine]),
    ]
    #expect(TodayReadingQueueModel.scrollTarget(for: .forYou, in: sections) == first.id)
    #expect(TodayReadingQueueModel.scrollTarget(for: .wine, in: sections) == wine.id)

    let afterFirstIsDisposed = [
      TodayReadingQueueModel.Section(role: .forYou, rows: [second]),
      sections[1],
    ]
    #expect(TodayReadingQueueModel.scrollTarget(for: .forYou, in: afterFirstIsDisposed) == second.id)
    #expect(TodayReadingQueueModel.scrollTarget(for: .wine, in: afterFirstIsDisposed) == wine.id)
  }

  @Test("queue order is one role-priority sequence across section boundaries")
  func rolePriorityOrder() {
    let rows = [
      TodayReadingQueueRequest.Row(
        id: UUID(10_003), title: "Offer", publisher: "Shop", role: .offers,
        arrivedAt: Date(timeIntervalSince1970: 300)),
      TodayReadingQueueRequest.Row(
        id: UUID(10_005), title: "Food", publisher: "Publisher", role: .food,
        arrivedAt: Date(timeIntervalSince1970: 250)),
      TodayReadingQueueRequest.Row(
        id: UUID(10_006), title: "Wine", publisher: "Vinous", role: .wine,
        arrivedAt: Date(timeIntervalSince1970: 225)),
      TodayReadingQueueRequest.Row(
        id: UUID(10_001), title: "Opinion", publisher: "Author", role: .opinion,
        arrivedAt: Date(timeIntervalSince1970: 100)),
      TodayReadingQueueRequest.Row(
        id: UUID(10_007), title: "Transactional", publisher: "Capital One", role: .transactional,
        arrivedAt: Date(timeIntervalSince1970: 350)),
      TodayReadingQueueRequest.Row(
        id: UUID(10_002), title: "News", publisher: "Publisher", role: .dailyNews,
        arrivedAt: Date(timeIntervalSince1970: 200)),
      TodayReadingQueueRequest.Row(
        id: UUID(10_004), title: "For you", publisher: "Person", role: .forYou,
        arrivedAt: Date(timeIntervalSince1970: 400)),
    ]

    expectNoDifference(
      ReadingQueueOrdering.ordered(rows, opinionChoice: .byNewsletter).map(\.role),
      [.forYou, .transactional, .dailyNews, .opinion, .food, .wine, .offers]
    )
  }

  @Test("rows within a role stay newest first with stable ID tie-breaking")
  func stableWithinRoleOrder() {
    let date = Date(timeIntervalSince1970: 100)
    let rows = [
      TodayReadingQueueRequest.Row(
        id: UUID(10_012), title: "B", publisher: "Publisher", role: .opinion, arrivedAt: date),
      TodayReadingQueueRequest.Row(
        id: UUID(10_011), title: "A", publisher: "Publisher", role: .opinion, arrivedAt: date),
      TodayReadingQueueRequest.Row(
        id: UUID(10_013), title: "New", publisher: "Publisher", role: .opinion,
        arrivedAt: Date(timeIntervalSince1970: 200)),
    ]

    #expect(ReadingQueueOrdering.ordered(rows, opinionChoice: .newestFirst).map(\.id) == [UUID(10_013), UUID(10_011), UUID(10_012)])
  }

  @Test("Opinion sorts by display name, then date and stable ID")
  func opinionByNewsletterOrder() {
    func row(_ id: Int, _ sender: String, _ timestamp: TimeInterval) -> TodayReadingQueueRequest.Row {
      TodayReadingQueueRequest.Row(
        id: UUID(id), title: "Issue", publisher: sender, role: .opinion,
        arrivedAt: Date(timeIntervalSince1970: timestamp))
    }
    let rows = [
      row(10_061, "Matt <matt@example.com>", 100),
      row(10_062, "González <g@example.com>", 200),
      row(10_063, " <z@example.com>", 500),
      row(10_064, "Gonzalez <g@example.com>", 300),
      row(10_065, "matt <matt@example.com>", 150),
      row(10_066, "Matt <matt@example.com>", 100),
    ]

    #expect(rows[2].newsletterName == "z@example.com")
    #expect(ReadingQueueOrdering.ordered(rows, opinionChoice: .byNewsletter).map(\.id) == [
      UUID(10_064), UUID(10_062), UUID(10_065), UUID(10_061), UUID(10_066), UUID(10_063),
    ])
    #expect(ReadingQueueOrdering.ordered(rows, opinionChoice: .newestFirst).map(\.id) == rows.sorted {
      if $0.arrivedAt != $1.arrivedAt { return $0.arrivedAt > $1.arrivedAt }
      return $0.id.uuidString < $1.id.uuidString
    }.map(\.id))
  }

  @Test("selection advances, falls back, and clears for a one-row queue")
  func selectionNeighbour() {
    let first = UUID(10_021), middle = UUID(10_022), last = UUID(10_023)
    let rows = [first, middle, last].map {
      TodayReadingQueueRequest.Row(id: $0, title: "Piece", publisher: "Publisher", role: .forYou,
        arrivedAt: .distantPast, isGmailSource: true)
    }
    #expect(ReadingQueueSelection.neighbour(of: middle, in: rows) == last)
    #expect(ReadingQueueSelection.neighbour(of: last, in: rows) == middle)
    #expect(ReadingQueueSelection.neighbour(of: first, in: [rows[0]]) == nil)
  }
}
