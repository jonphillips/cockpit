@testable import CockpitCore
import Foundation
import Testing

struct SenderNameRowTests {
  private func listRow(publisher: String) -> ContentPieceListRequest.Row {
    .init(id: UUID(), title: "T", publisher: publisher, publishedAt: nil, streamName: nil,
      laterAddedAt: nil, libraryAddedAt: nil)
  }

  @Test func namesReplaceAddressesButBareValuesStay() {
    #expect(listRow(publisher: "Feed Me <a@example.com>").publisherName == "Feed Me")
    #expect(listRow(publisher: "a@example.com").publisherName == "a@example.com")
    #expect(listRow(publisher: "The Daily Feed").publisherName == "The Daily Feed")
    #expect(listRow(publisher: "\"Feed, Me\" <a@example.com>").publisherName == "Feed, Me")
  }

  @Test func aFeedPublisherIsUnchanged() {
    #expect(listRow(publisher: "The Daily Feed <NYC>").publisherName == "The Daily Feed <NYC>")
    #expect(listRow(publisher: "Publisher").publisherName == "Publisher")
  }
}
