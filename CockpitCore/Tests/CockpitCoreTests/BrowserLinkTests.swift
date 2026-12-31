@testable import CockpitCore
import CustomDump
import Dependencies
import DependenciesTestSupport
import Foundation
import SQLiteData
import Testing

struct LinkRouteTests {
  @Test("Web links open in the browser; mail and Apple News go to the system")
  func routesBySchemeAndHost() {
    for value in [
      "https://example.com/story", "http://example.com/story", "HTTPS://Example.com/story",
      "https://news.apple.example.com/story",
    ] {
      let url = URL(string: value)!
      #expect(LinkRoute(url: url) == .browser(url))
    }
    for value in ["mailto:help@example.com", "https://apple.news/AbC123", "https://Apple.News/AbC123"] {
      let url = URL(string: value)!
      #expect(LinkRoute(url: url) == .system(url))
    }
    for value in ["javascript:alert(1)", "file:///tmp/a.html", "about:blank", "https:invalid"] {
      #expect(LinkRoute(url: URL(string: value)) == nil)
    }
  }

  @Test(arguments: [
    ("https://news.example.com/p/one", "<https://news.example.com/p/one>"),
    ("https://news.example.com/p/one", "<mailto:list@example.com>, <https://news.example.com/p/one>"),
    ("https://news.example.com/p/one", "<https://news.example.com\r\n /p/one> (web copy)"),
    ("https://news.example.com/p/one", "https://news.example.com/p/one"),
  ])
  func webAddressFromEitherHeader(expected: String, header: String) {
    #expect(provenance(listPost: header).webVersionURL?.absoluteString == expected)
    #expect(provenance(archivedAt: header).webVersionURL?.absoluteString == expected)
  }

  @Test(arguments: [
    nil, "", "NO (posting not allowed)", "<mailto:list@example.com>", "<http://news.example.com/p/one>",
    "<https:invalid>",
  ] as [String?])
  func noWebAddress(header: String?) {
    #expect(provenance(listPost: header, archivedAt: header).webVersionURL == nil)
  }

  @Test("Archived-At names the message itself, so it wins; a mailto one falls through to List-Post")
  func headerPrecedence() {
    let archived = "<https://archive.example.com/one>"
    let post = "<https://news.example.com/p/one>"
    #expect(provenance(listPost: post, archivedAt: archived).webVersionURL?.host() == "archive.example.com")
    #expect(
      provenance(listPost: post, archivedAt: "<mailto:a@example.com>").webVersionURL?.host() == "news.example.com")
  }

  @Test func ingestRetainsBothHeaders() {
    let message = GmailInboxMessage(
      id: "m1", threadID: "t1",
      headers: [
        .init(name: "list-post", value: "<https://news.example.com/p/one>"),
        .init(name: "Archived-At", value: "<https://archive.example.com/one>"),
      ])
    let provenance = GmailArtifactProvenance.make(accountID: "reader@example.com", message: message)
    #expect(provenance.listPost == "<https://news.example.com/p/one>")
    #expect(provenance.archivedAt == "<https://archive.example.com/one>")
  }

  @Test("A row written before the headers were kept still decodes, with no web address")
  func legacyProvenanceDecodes() throws {
    let legacy = """
      {"accountID":"reader@example.com","messageID":"m1","threadID":"t1","toRecipientCount":1,"ccRecipientCount":0}
      """
    let provenance = try JSONDecoder().decode(GmailArtifactProvenance.self, from: Data(legacy.utf8))
    #expect(provenance.listPost == nil)
    #expect(provenance.archivedAt == nil)
    #expect(provenance.webVersionURL == nil)
  }

  private func provenance(listPost: String? = nil, archivedAt: String? = nil) -> GmailArtifactProvenance {
    GmailArtifactProvenance(
      accountID: "reader@example.com", messageID: "m1", threadID: "t1", rfcMessageID: nil,
      listUnsubscribe: nil, listID: nil, precedence: nil, senderAddress: nil, sendingDomain: nil,
      dkimDomain: nil, toRecipientCount: 1, ccRecipientCount: 0, listPost: listPost, archivedAt: archivedAt)
  }
}

@Suite(
  .serialized,
  .dependencies {
    $0.uuid = .incrementing
    $0.date.now = Date(timeIntervalSince1970: 10_000)
    try $0.bootstrapDatabase()
  }
)
@MainActor
struct BrowserSessionTests {
  @Dependency(\.defaultDatabase) private var database

  @Test func readerShowsOpenOnWebForADeclaredAddress() async throws {
    let declared = try await seedMail("declared", listPost: "<https://news.example.com/p/one>")
    let mailOnly = try await seedMail("mail-only", listPost: "<mailto:list@example.com>")

    let reader = ContentPieceReaderModel(contentPieceID: declared)
    try await reader.$content.load()
    await reader.loadMailMessageLink()
    #expect(reader.webVersionURL?.absoluteString == "https://news.example.com/p/one")

    let other = ContentPieceReaderModel(contentPieceID: mailOnly)
    try await other.$content.load()
    await other.loadMailMessageLink()
    #expect(other.webVersionURL == nil)
  }

  @Test(arguments: [EmailTreatment.personal, .transactional, .newsletter, .offer, nil] as [EmailTreatment?])
  func browserFromMailCarriesItsPrivacy(treatment: EmailTreatment?) async throws {
    let id = try await seedMail("privacy", treatment: treatment)
    let reader = ContentPieceReaderModel(contentPieceID: id)
    try await reader.$content.load()
    #expect(reader.openLink(URL(string: "https://example.com/a")!) == nil)
    #expect(
      reader.browser?.excludesPassageFromExport
        == (treatment == nil || treatment == .personal || treatment == .transactional))
  }

  @Test func aPieceNotYetLoadedIsPrivate() async throws {
    let reader = ContentPieceReaderModel(contentPieceID: UUID())
    _ = reader.openLink(URL(string: "https://example.com/a")!)
    #expect(reader.browser?.excludesPassageFromExport == true)
  }

  @Test func systemLinksOpenNoBrowser() async throws {
    let reader = ContentPieceReaderModel(contentPieceID: UUID())
    let mail = URL(string: "mailto:help@example.com")!
    #expect(reader.openLink(mail) == mail)
    #expect(reader.browser == nil)
  }

  @Test func browseOpensEmptyAndPublic() {
    let list = ContentPieceListModel()
    list.browseButtonTapped()
    #expect(list.browser?.startURL == nil)
    #expect(list.browser?.loadURL == nil)
    #expect(list.browser?.excludesPassageFromExport == false)
  }

  @Test func cleartextLinksLoadOverHTTPSAndSafariGetsThePageOnScreen() {
    let link = URL(string: "http://example.com/a?b=c")!
    let browser = BrowserModel(url: link, excludesPassageFromExport: false)
    #expect(browser.loadURL?.absoluteString == "https://example.com/a?b=c")
    #expect(browser.safariURL(currentPage: nil) == link)
    #expect(browser.safariURL(currentPage: browser.loadURL) == link)
    let page = URL(string: "https://example.com/next")!
    #expect(browser.safariURL(currentPage: page) == page)
  }

  @Test("Opening and closing the browser is not leaving the piece")
  func browserFiresNoOnLeavePolicy() async throws {
    let id = try await seedMail("series")
    try await database.write { db in
      try GmailSeriesDispositionOperations.declare(seriesKey: "morning.example.com", at: .distantPast, in: db)
    }
    let log = CallLog()
    try await withDependencies {
      $0.gmailDispositionClient = log.client
    } operation: {
      let queue = TodayReadingQueueModel(dispositionQueue: GmailDispositionQueue())
      try await queue.$content.load()
      queue.selectedContentPieceID = id
      queue.markPresented(id)

      let reader = ContentPieceReaderModel(contentPieceID: id)
      try await reader.$content.load()
      _ = reader.openLink(URL(string: "https://news.example.com/p/one")!)
      #expect(reader.browser != nil)
      reader.browser = nil

      expectNoDifference(queue.selectedContentPieceID, id)
      #expect(queue.lastDisposition == nil)
      expectNoDifference(log.calls, [])

      // Leaving the piece itself still applies the policy.
      await queue.applySeriesTrashOnLeave(id)
      expectNoDifference(log.calls, ["trash:series"])
    }
  }

  private func seedMail(
    _ messageID: String, treatment: EmailTreatment? = .newsletter, listPost: String? = nil
  ) async throws -> ContentPiece.ID {
    let pieceID = UUID()
    let provenance = GmailArtifactProvenance(
      accountID: "reader@example.com", messageID: messageID, threadID: "thread-\(messageID)",
      rfcMessageID: nil, listUnsubscribe: nil, listID: "morning.example.com", precedence: "bulk",
      senderAddress: "morning@example.com", sendingDomain: "example.com", dkimDomain: "example.com",
      toRecipientCount: 1, ccRecipientCount: 0, listPost: listPost)
    let json = String(decoding: try JSONEncoder().encode(provenance), as: UTF8.self)
    try await database.write { db in
      try ContentPiece.insert {
        ContentPiece.Draft(
          id: pieceID, kind: .email, title: "Subject \(messageID)", creator: "morning@example.com",
          publisher: "morning@example.com", publishedAt: .distantPast, emailTreatment: treatment,
          createdAt: .distantPast)
      }.execute(db)
      try Artifact.insert {
        Artifact.Draft(
          id: UUID(), transport: .gmail, providerID: "gmail:reader@example.com:message:\(messageID)",
          acquiredAt: .distantPast, rawSourceText: "<p>Readable body.</p>", providerProvenance: json,
          contentPieceID: pieceID)
      }.execute(db)
    }
    return pieceID
  }
}
