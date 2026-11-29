import CockpitCore
import DependenciesTestSupport
import Testing

@Suite(.dependencies {
  try $0.bootstrapDatabase()
})
@MainActor struct CompactNavigationColumnTests {
  @Test func splitViewsStartOnTheirUsefulCompactColumn() {
    let feeds = ListedFeedsModel()
    let process = TodayReadingQueueModel()
    let contentList = ContentPieceListModel()

    #expect(feeds.preferredCompactColumn == .detail)
    #expect(process.preferredCompactColumn == .sidebar)
    #expect(contentList.preferredCompactColumn == .sidebar)
    #expect(!TodayReadingQueueModel.shouldSelectInitialPiece(isCompactWidth: true))
    #expect(TodayReadingQueueModel.shouldSelectInitialPiece(isCompactWidth: false))
  }

  @Test func openingAPieceFromOutsideProcessShowsTheReader() {
    let process = TodayReadingQueueModel()
    let id = ContentPiece.ID(uuidString: "00000000-0000-0000-0000-000000000036")!

    process.open(id)

    #expect(process.selectedContentPieceID == id)
    #expect(process.preferredCompactColumn == .detail)
  }
}
