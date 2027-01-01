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

  @Test func storedPublisherIsUnchangedAndIdentityStillConverges() {
    let header = "Feed Me <a@example.com>"
    let row = listRow(publisher: header)
    #expect(row.publisher == header)
    func id() -> UUID {
      ContentIdentity.derive(for: .init(providerStableID: nil, title: "Issue 4", publisher: header))
    }
    #expect(id() == id())
    let shown = ContentIdentity.derive(for: .init(title: "Issue 4", publisher: row.publisherName))
    #expect(shown != id())
  }
}
