@testable import CockpitCore
import CustomDump
import Dependencies
import DependenciesTestSupport
import Foundation
import SQLiteData
import Synchronization
import Testing

private let address = "https://www.example.com/story"
private let storyHTML = "<html><head><title>Story</title></head><body><p>A full account of the invented soap, told at length.</p></body></html>"

private let pieceID = KeptPageOperations.pieceID(for: URL(string: address)!)

@Suite(
  .serialized,
  .dependencies {
    $0.uuid = .incrementing
    $0.date.now = Date(timeIntervalSince1970: 1_000_000)
    try $0.bootstrapDatabase()
  }
)
@MainActor
struct BrowserCaptureTests {
  @Dependency(\.defaultDatabase) private var database

  // MARK: Add Note

  @Test func addNoteTakesTheSelectionAndKeepsNoPage() async throws {
    let browser = browser()
    await browser.addNoteTapped(page(selection: "  invented soap \n"))
    let capture = try noteCapture(browser)
    #expect(capture.passage == "invented soap")
    #expect(capture.html == nil)
    #expect(await browser.saveNote(capture, words: ""))

    let note = try #require(try await notes().first)
    #expect(note.passage == "invented soap")
    #expect(note.words == nil)
    #expect(note.sourceTitle == "Story")
    #expect(note.sourcePublisher == "example.com")
    #expect(note.sourceURL == address)
    #expect(note.contentPieceID == nil)
    #expect(!note.excludesPassageFromExport)
    try await database.read { db in
      try #expect(ContentPiece.fetchCount(db) == 0)
      try #expect(LibraryMembership.fetchCount(db) == 0)
    }
  }

  @Test func addNoteWithoutASelectionTakesWordsOnly() async throws {
    let browser = browser()
    await browser.addNoteTapped(page())
    let capture = try noteCapture(browser)
    #expect(capture.passage == nil)
    #expect(await !browser.saveNote(capture, words: " "))
    #expect(await browser.saveNote(capture, words: "Try this"))
    let note = try #require(try await notes().first)
    #expect(note.passage == nil)
    #expect(note.words == "Try this")
  }

  @Test func addNoteLinksToAPieceAlreadyHeld() async throws {
    let browser = browser()
    await browser.keepPageTapped(page())
    await browser.addNoteTapped(page(url: address + "/?utm_medium=email#part", selection: "soap"))
    #expect(await browser.saveNote(try noteCapture(browser), words: ""))
    let note = try #require(try await notes().first)
    #expect(note.contentPieceID == pieceID)
    #expect(note.sourceURL == address + "/?utm_medium=email#part")
  }

  // MARK: Keep Page

  @Test(arguments: ["", "invented soap"])
  func keepPageMakesAnArticleInTheLibrary(selection: String) async throws {
    let browser = browser()
    await browser.keepPageTapped(page(url: address + "?utm_source=x", selection: selection))
    #expect(browser.errorMessage == nil)
    #expect(browser.confirmation?.message == "Page kept in your Library.")

    try await database.read { db in
      let piece = try #require(try ContentPiece.find(pieceID).fetchOne(db))
      #expect(piece.kind == .article)
      #expect(piece.title == "Story")
      #expect(piece.publisher == "example.com")
      #expect(piece.canonicalURL == address)
      #expect(piece.bodyCompleteness == .full)
      #expect(piece.isSubstantivePrimary == nil)
      let artifact = try #require(try Artifact.all.fetchOne(db))
      #expect(artifact.transport == .web)
      #expect(artifact.streamID == nil)
      #expect(artifact.rawSourceText == storyHTML)
      try #expect(NormalizedTextOperations.text(for: pieceID, in: db) == "A full account of the invented soap, told at length.")
      try #expect(LibraryMembership.find(pieceID).fetchOne(db)?.admittedBy == "explicit")
      try #expect(LibraryNormalizedText.find(pieceID).fetchOne(db)?.utf8 != nil)
      try #expect(SharedContentPiece.find(pieceID).fetchOne(db) != nil)
      try #expect(Note.fetchCount(db) == 0)
    }
    let reader = ContentPieceReaderModel(contentPieceID: pieceID)
    try await reader.$content.load()
    await reader.prepareKeptPage()
    guard case .inline = reader.bodyPresentation else {
      Issue.record("A kept page shows its text: \(reader.bodyPresentation)")
      return
    }
  }

  @Test func keepingTheSameAddressTwiceMakesOnePiece() async throws {
    let browser = browser()
    await browser.keepPageTapped(page(url: address))
    await browser.keepPageTapped(page(url: "https://WWW.Example.com/story/?fbclid=1#top"))
    try await database.read { db in
      try #expect(ContentPiece.fetchCount(db) == 1)
      try #expect(Artifact.fetchCount(db) == 1)
      try #expect(LibraryMembership.fetchCount(db) == 1)
    }
  }

  @Test func aShorterCaptureNeverReplacesFullerText() async throws {
    let browser = browser()
    await browser.keepPageTapped(page())
    await browser.keepPageTapped(page(dom: "<p>Sign in.</p>"))
    try await database.read { db in
      try #expect(NormalizedTextOperations.text(for: pieceID, in: db)?.hasPrefix("A full account") == true)
      try #expect(Artifact.all.fetchOne(db)?.rawSourceText == storyHTML)
    }
    let longer = "<p>A full account of the invented soap, told at length. And then a second chapter.</p>"
    await browser.keepPageTapped(page(dom: longer))
    try await database.read { db in
      try #expect(NormalizedTextOperations.text(for: pieceID, in: db)?.hasSuffix("second chapter.") == true)
      try #expect(Artifact.all.fetchOne(db)?.rawSourceText == longer)
    }
  }

  @Test func aLongerPaywalledCaptureNeverReplacesAFullText() async throws {
    let browser = browser()
    await browser.keepPageTapped(page())
    let paywalled = "<p>\(String(repeating: "word ", count: 50)) Subscribe to read the rest.</p>"
    await browser.keepPageTapped(page(dom: paywalled))
    try await database.read { db in
      try #expect(NormalizedTextOperations.text(for: pieceID, in: db)?.hasPrefix("A full account") == true)
      try #expect(ContentPiece.find(pieceID).fetchOne(db)?.bodyCompleteness == .full)
    }
  }

  @Test func keepingConvergesWithAPieceAFeedMade() async throws {
    let fed = try await ingestFeed()
    let before = try await database.read { db in try #require(try ContentPiece.find(fed).fetchOne(db)) }
    #expect(fed == pieceID)

    let browser = browser()
    await browser.keepPageTapped(page(title: "The page's own title", dom: "<p>Short.</p>"))
    try await database.read { db in
      let after = try #require(try ContentPiece.find(fed).fetchOne(db))
      try #expect(ContentPiece.fetchCount(db) == 1)
      #expect(after.title == before.title)
      #expect(after.publisher == before.publisher)
      try #expect(NormalizedTextOperations.text(for: fed, in: db)?.hasPrefix("The feed carried") == true)
      try #expect(LibraryMembership.find(fed).fetchOne(db) != nil)
      try #expect(Artifact.fetchCount(db) == 2)
    }
  }

  // MARK: A Stream delivering the same address

  @Test func aFeedNeverShortensAKeptPage() async throws {
    await browser().keepPageTapped(page())
    try await ingestFeed(description: "Short teaser.")
    try await database.read { db in
      try #expect(NormalizedTextOperations.text(for: pieceID, in: db)?.hasPrefix("A full account") == true)
      try #expect(ContentPiece.find(pieceID).fetchOne(db)?.bodyCompleteness == .full)
    }
  }

  /// The other device holds the synced Library text but no record of the capture.
  @Test func aFeedNeverLowersALibraryPiecesCompleteness() async throws {
    await browser().keepPageTapped(page())
    try await database.write { db in try Artifact.all.delete().execute(db) }
    try await ingestFeed(description: "Short. Subscribe to read the rest.")
    try await database.read { db in
      try #expect(NormalizedTextOperations.text(for: pieceID, in: db)?.hasPrefix("A full account") == true)
      try #expect(ContentPiece.find(pieceID).fetchOne(db)?.bodyCompleteness == .full)
    }
  }

  /// A short feed description reads as complete, so length has to protect the text on every device.
  @Test func aFeedNeverShortensAPageKeptOnAnotherDevice() async throws {
    await browser().keepPageTapped(page())
    try await database.write { db in try Artifact.all.delete().execute(db) }
    try await ingestFeed(description: "Short teaser.")
    try await database.read { db in
      try #expect(NormalizedTextOperations.text(for: pieceID, in: db)?.hasPrefix("A full account") == true)
      let synced = try #require(try LibraryNormalizedText.find(pieceID).fetchOne(db)?.utf8)
      #expect(String(decoding: synced, as: UTF8.self).hasPrefix("A full account"))
    }
  }

  /// The page's footer makes it read as cut off, and the feed's teaser reads as complete.
  @Test func aFeedTeaserNeverHoldsBackAFullerPage() async throws {
    try await ingestFeed(description: "Short teaser.")
    let article = String(repeating: "word ", count: 200)
    await browser().keepPageTapped(page(dom: "<p>\(article)</p><p>Become a subscriber</p>"))
    try await database.read { db in
      try #expect(NormalizedTextOperations.text(for: pieceID, in: db)?.hasPrefix("word word") == true)
    }
  }

  @Test func aPageKeptOnAnotherDeviceStaysOut() async throws {
    await browser().keepPageTapped(page())
    try await database.write { db in try Artifact.all.delete().execute(db) }
    try await ingestFeed()
    try await database.read { db in
      try #expect(EditionPlanner().buildPlan(previousEditionID: nil, since: nil, in: db).candidates.isEmpty)
    }
  }

  @Test func aPageKeptBeforeItsFeedDeliveredItStaysOut() async throws {
    await browser().keepPageTapped(page())
    try await ingestFeed()
    try await database.read { db in
      try #expect(EditionPlanner().buildPlan(previousEditionID: nil, since: nil, in: db).candidates.isEmpty)
    }
  }

  @Test func keepingAPieceAFeedAlreadyMadeLeavesItDueForTheEdition() async throws {
    let fed = try await ingestFeed()
    try await database.write { db in
      try Artifact.all.update { $0.acquiredAt = #bind(Date(timeIntervalSince1970: 1)) }.execute(db)
    }
    await browser().keepPageTapped(page())
    try await database.read { db in
      let plan = try EditionPlanner().buildPlan(previousEditionID: nil, since: nil, in: db)
      expectNoDifference(plan.candidates.map(\.id), [fed])
      expectNoDifference(plan.candidates.first?.stream.name, "Example")
    }
  }

  // MARK: Out of composition

  @Test func aKeptPageStaysOutOfTodayProcessAndEditions() async throws {
    await browser().keepPageTapped(page())
    try await database.read { db in
      let plan = try EditionPlanner().buildPlan(previousEditionID: nil, since: nil, in: db)
      #expect(plan.candidates.isEmpty)
      #expect(plan.contexts.isEmpty)
      try #expect(EditionEntry.fetchCount(db) == 0)
    }
    let today = TodayModel()
    try await today.$content.load()
    #expect(today.content.rows.isEmpty)
    let queue = TodayReadingQueueModel()
    try await queue.$content.load()
    #expect(queue.rows.isEmpty)
    try await database.read { db in
      let piece = try #require(try ContentPiece.find(pieceID).fetchOne(db))
      #expect(piece.summary == nil)
      #expect(piece.subjects == nil)
      try #expect(PendingFind.fetchCount(db) == 0)
    }
  }

  @Test func closingTheDayNeverAgesAKeptEssentialPiece() async throws {
    let edition = Edition(id: UUID(), date: Date(timeIntervalSince1970: 0), state: .open)
    let id = pieceID
    try await database.write { db in
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(
          id: id, kind: .article, title: "Carried", publisher: "Example", canonicalURL: address,
          isSubstantivePrimary: true, createdAt: edition.date))
      }.execute(db)
      try Edition.insert { Edition.Draft(edition) }.execute(db)
      try EditionEntry.insert {
        EditionEntry.Draft(EditionEntry(
          id: EditionEntry.id(edition: edition.id, piece: id), editionID: edition.id, contentPieceID: id,
          section: .essentials, rank: 1, entryState: .seen, firstAdmittedEditionID: edition.id,
          timesCarried: EditionPolicy.carryoverBudget, isFromEssentialStream: true))
      }.execute(db)
    }
    await browser().keepPageTapped(page())
    try await database.write { db in try EditionOperations.finalize(edition, in: db) }
    try await database.read { db in try #expect(EditionEntry.all.fetchOne(db)?.entryState == .carried) }
  }

  /// A carried Essential piece can reach this device with no Artifact of its own.
  @Test func keepingACarriedPieceLeavesItEssential() async throws {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let previous = Edition(id: UUID(), date: now.addingTimeInterval(-86_400), state: .closed)
    let id = pieceID
    try await database.write { db in
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(
          id: id, kind: .article, title: "Carried", publisher: "Example", canonicalURL: address,
          isSubstantivePrimary: true, createdAt: previous.date))
      }.execute(db)
      try Edition.insert { Edition.Draft(previous) }.execute(db)
      try EditionEntry.insert {
        EditionEntry.Draft(EditionEntry(
          id: EditionEntry.id(edition: previous.id, piece: id), editionID: previous.id, contentPieceID: id,
          section: .essentials, rank: 1, entryState: .carried, firstAdmittedEditionID: previous.id,
          timesCarried: 0, isFromEssentialStream: true))
      }.execute(db)
    }
    await browser().keepPageTapped(page())
    try await database.read { db in
      let plan = try EditionPlanner().buildPlan(previousEditionID: previous.id, since: previous.date, on: now, in: db)
      #expect(plan.contexts[id]?.isFromEssentialStream == true)
      #expect(plan.candidates.isEmpty)
    }
  }

  // MARK: Keep as Find

  @Test func keepAsFindKeepsTheSelectionAndCanGoToNewYork() async throws {
    let sent = Mutex<[NewYorkReminder]>([])
    let browser = withDependencies {
      $0.newYorkListClient = NewYorkListClient(
        requestAccess: { true }, lists: { [] }, add: { reminder, _ in sent.withLock { $0.append(reminder) } },
        selected: { "list" }, select: { _ in })
    } operation: {
      self.browser()
    }
    await browser.keepFindTapped(page(selection: "Invented soap", links: ["https://shop.example/item"]))
    let capture = try findCapture(browser)
    #expect(capture.passage == "Invented soap")
    // Nothing is kept until Jon saves the form.
    try await database.read { db in try #expect(ContentPiece.fetchCount(db) == 0) }
    #expect(await browser.saveFind(capture, name: "Soap", kind: "product", linkURL: capture.links.first?.absoluteString))
    #expect(browser.confirmation?.message == "Kept as a Find.")

    let findID = try #require(browser.confirmation?.findID)
    try await database.read { db in
      let find = try #require(try PendingFind.find(findID).fetchOne(db))
      #expect(find.state == .confirmed)
      #expect(find.contentPieceID == pieceID)
      #expect(find.descriptor == "Invented soap")
      #expect(find.sourceURL == "https://shop.example/item")
      let note = try #require(try Note.all.fetchOne(db))
      #expect(note.findID == findID)
      #expect(note.passage == "Invented soap")
      #expect(note.linkURL == "https://shop.example/item")
      let webArtifacts = try Artifact.where { $0.contentPieceID.eq(pieceID) }.fetchAll(db)
      #expect(webArtifacts.map(\.transport) == [.web])
      try #expect(LibraryMembership.find(pieceID).fetchOne(db) == nil)
    }

    await browser.sendToNewYorkList()
    #expect(browser.errorMessage == nil)
    #expect(sent.withLock { $0.map(\.title) } == ["Soap"])
    #expect(browser.confirmation?.findID == nil)
    try await database.read { db in try #expect(PendingFind.find(findID).fetchOne(db)?.state == .onErrandList) }
  }

  @Test func keepAsFindWithoutASelectionStartsEmptyAndMakesNoNote() async throws {
    let browser = browser()
    await browser.keepFindTapped(page())
    let capture = try findCapture(browser)
    #expect(capture.passage == nil)
    #expect(await browser.saveFind(capture, name: "Soap", kind: "product"))
    try await database.read { db in
      try #expect(PendingFind.all.fetchOne(db)?.state == .confirmed)
      try #expect(PendingFind.all.fetchOne(db)?.descriptor == "")
      try #expect(Note.fetchCount(db) == 0)
      try #expect(ContentPiece.fetchCount(db) == 1)
      #expect(try PendingFind.all.fetchOne(db)?.sourceURL == address)
      let artifacts = try ArtifactScreenRead.fetchAll(db)
      #expect(try TodayRequest().fetch(db, artifacts: artifacts).rows.contains { $0.id == pieceID } == false)
      try #expect(EditionEntry.fetchCount(db) == 0)
    }
  }

  @Test func keepingFindDoesNotRemoveExistingLibraryMembership() async throws {
    let browser = browser()
    await browser.keepPageTapped(page())
    let wasInLibrary = try await database.read { db in try LibraryMembership.find(pieceID).fetchOne(db) != nil }
    #expect(wasInLibrary)
    await browser.keepFindTapped(page(selection: "Invented soap"))
    #expect(await browser.saveFind(try findCapture(browser), name: "Soap", kind: "product"))
    let remainsInLibrary = try await database.read { db in try LibraryMembership.find(pieceID).fetchOne(db) != nil }
    #expect(remainsInLibrary)
  }

  // MARK: Teach Cockpit

  @Test(arguments: ["", "invented soap"])
  func teachKeepsThePageFirstAndLeavesTheReasonToJon(selection: String) async throws {
    let browser = browser()
    await browser.teachTapped(page(selection: selection))
    guard case let .teach(reader, passage) = browser.sheet else {
      Issue.record("Teach opens the teaching sheet")
      return
    }
    #expect(reader.contentPieceID == pieceID)
    #expect(reader.row?.title == "Story")
    #expect(reader.teachingReason.isEmpty)
    #expect(passage == (selection.isEmpty ? nil : selection))
    #expect(browser.confirmation?.message == "Page kept in your Library.")
    let saved = try await notes()
    expectNoDifference(saved.map(\.passage), selection.isEmpty ? [] : [selection])
    try await database.read { db in
      try #expect(LibraryMembership.find(pieceID).fetchOne(db) != nil)
      try #expect(PersonalKnowledgeTeaching.fetchCount(db) == 0)
      try #expect(PersonalKnowledgeClaim.fetchCount(db) == 0)
    }
  }

  // MARK: Privacy and failures

  @Test func everyNoteFromAPrivateSessionIsExcluded() async throws {
    let browser = BrowserModel(url: URL(string: address), excludesPassageFromExport: true)
    await browser.addNoteTapped(page(url: "https://elsewhere.example.org/far", selection: "one"))
    #expect(await browser.saveNote(try noteCapture(browser), words: ""))
    await browser.keepFindTapped(page(url: "https://elsewhere.example.org/farther", selection: "two"))
    #expect(await browser.saveFind(try findCapture(browser), name: "Two", kind: "product"))
    await browser.teachTapped(page(url: "https://elsewhere.example.org/farthest", selection: "three"))
    let saved = try await notes()
    expectNoDifference(Set(saved.compactMap(\.passage)), ["one", "two", "three"])
    #expect(saved.allSatisfy { $0.excludesPassageFromExport })
  }

  @Test("A kept page doesn't record its session, so its Reader and Open Original count as private")
  func aKeptPageIsPrivateInTheReader() async throws {
    await browser().keepPageTapped(page())

    let reader = try await reader()
    #expect(reader.noteSource.excludesPassageFromExport)
    #expect(reader.openLink(URL(string: address)!) == nil)
    #expect(reader.browser?.excludesPassageFromExport == true)
  }

  @Test(arguments: [true, false])
  func aBrowserNoteDecidesForAKeptPage(isPrivate: Bool) async throws {
    let browser = BrowserModel(url: URL(string: address), excludesPassageFromExport: isPrivate)
    // Made before the page is kept, so only its address ties it to the piece.
    await browser.addNoteTapped(page(url: address + "#part", selection: "soap"))
    #expect(await browser.saveNote(try noteCapture(browser), words: ""))
    await browser.keepPageTapped(page())

    #expect(try await reader().noteSource.excludesPassageFromExport == isPrivate)
  }

  @Test func onePrivateNoteOutweighsAPublicOneInTheReader() async throws {
    for isPrivate in [false, true] {
      let browser = BrowserModel(url: URL(string: address), excludesPassageFromExport: isPrivate)
      await browser.keepFindTapped(page(selection: "soap"))
      #expect(await browser.saveFind(try findCapture(browser), name: "Soap", kind: "product"))
    }
    #expect(try await reader().noteSource.excludesPassageFromExport)
  }

  @Test func aKeptPageAStreamDeliveredIsPublicInTheReader() async throws {
    await browser().keepPageTapped(page())
    #expect(try await ingestFeed() == pieceID)
    #expect(try await !reader().noteSource.excludesPassageFromExport)
  }

  @Test func nothingIsSavedWithoutAWebPageOrReadableText() async throws {
    let browser = browser()
    await browser.keepPageTapped(page(url: "about:blank"))
    #expect(browser.errorMessage == "Open a web page first.")
    for dom in [nil, "<html><body></body></html>"] as [String?] {
      await browser.keepPageTapped(page(dom: dom))
      #expect(browser.errorMessage == "Couldn't read this page. Try again once it has loaded.")
      await browser.keepFindTapped(page(dom: dom))
      await browser.teachTapped(page(dom: dom))
      #expect(browser.sheet == nil)
    }
    try await database.read { db in try #expect(ContentPiece.fetchCount(db) == 0) }
  }

  @Test func aPageThatChangesWhileBeingReadIsNotSaved() async throws {
    let browser = browser()
    let reads = Mutex(0)
    var moving = page()
    moving.url = { reads.withLock { $0 += 1; return URL(string: "https://example.com/\($0)") } }
    await browser.keepPageTapped(moving)
    #expect(browser.errorMessage == "The page changed while Cockpit was reading it. Try again.")
    try await database.read { db in try #expect(ContentPiece.fetchCount(db) == 0) }
  }

  // MARK: Helpers

  private func browser() -> BrowserModel {
    BrowserModel(url: URL(string: address), excludesPassageFromExport: false)
  }

  private func reader() async throws -> ContentPieceReaderModel {
    let reader = ContentPieceReaderModel(contentPieceID: pieceID)
    try await reader.$content.load()
    return reader
  }

  private func page(
    url: String = address, title: String = "Story", selection: String = "", links: [String] = [], dom: String? = storyHTML
  ) -> BrowserPage {
    BrowserPage(url: { URL(string: url) }, title: { title },
      selection: { PageSelection(text: selection, links: links.compactMap(URL.init(string:))) }, dom: { dom })
  }

  private func noteCapture(_ browser: BrowserModel) throws -> PageCapture {
    guard case let .note(capture) = browser.sheet else { throw MissingSheet() }
    return capture
  }

  private func findCapture(_ browser: BrowserModel) throws -> PageCapture {
    guard case let .find(capture) = browser.sheet else { throw MissingSheet() }
    return capture
  }

  private struct MissingSheet: Error {}

  private func notes() async throws -> [Note] {
    try await database.read { db in try Note.order { $0.passage }.fetchAll(db) }
  }

  @discardableResult
  private func ingestFeed(
    description: String = "The feed carried the whole article, at far greater length than the page does."
  ) async throws -> ContentPiece.ID {
    let stream = Stream(
      id: UUID(), name: "Example", publisher: "Example Weekly", transport: .rss,
      locator: "https://www.example.com/feed")
    try await database.write { db in try Stream.insert { Stream.Draft(stream) }.execute(db) }
    let rss = """
      <?xml version="1.0"?><rss version="2.0"><channel><title>Example</title><item>
      <title>Invented soap</title><link>\(address)</link>
      <description>\(description)</description>
      </item></channel></rss>
      """
    let ingestor = FeedIngestor(client: FeedClient { _ in Data(rss.utf8) })
    return try #require(try await ingestor.ingest(stream: stream, into: database).first).id
  }
}
