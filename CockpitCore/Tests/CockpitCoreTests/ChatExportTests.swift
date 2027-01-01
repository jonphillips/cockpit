@testable import CockpitCore
import CustomDump
import Dependencies
import DependenciesTestSupport
import Foundation
import SQLiteData
import Testing

private let made = Date(timeIntervalSince1970: 1_000_000)
private let address = "https://www.example.com/story"
private let storyHTML = "<html><body><p>A full account of the invented soap, told at length.</p></body></html>"

@Suite(
  .serialized,
  .dependencies {
    $0.uuid = .incrementing
    $0.date.now = made
    try $0.bootstrapDatabase()
  }
)
@MainActor
struct ChatExportTests {
  @Dependency(\.defaultDatabase) private var database
  @Dependency(\.uuid) private var uuid

  // MARK: Notes

  @Test func aWithheldNoteCarriesOnlyItsWordsAndDate() async throws {
    let source = NoteSource(
      title: "Lunch on Friday", publisher: "Pat Example <pat@example.com>",
      url: address, excludesPassageFromExport: true)
    try await addNote(passage: "Meet me at the usual place", words: "Book a table", source: source)
    try await addNote(passage: "Only a passage", words: nil, source: source)

    let notes = try await export().notes
    expectNoDifference(notes, [CockpitChatExport.Note(date: made, words: "Book a table")])
  }

  @Test(arguments: [EmailTreatment.personal, .transactional, nil])
  func aNoteOnMailThatIsNowPrivateIsWithheld(treatment: EmailTreatment?) async throws {
    let pieceID = try await addMail(treatment: treatment)
    try await addNote(
      passage: "A line from the message", words: "Mine",
      source: .init(contentPieceID: pieceID, title: "Subject", publisher: "Pat <pat@example.com>"))

    let notes = try await export().notes
    expectNoDifference(notes, [CockpitChatExport.Note(date: made, words: "Mine")])
  }

  @Test func aNewsletterNoteKeepsItsPassageAndDropsItsSender() async throws {
    let pieceID = try await addMail(treatment: .newsletter)
    try await addNote(
      passage: "Try the soap. Write to shop@example.com.", words: nil,
      source: .init(contentPieceID: pieceID, title: "Issue 4", publisher: "The Example <news@example.com>"))

    let notes = try await export().notes
    expectNoDifference(
      notes,
      [CockpitChatExport.Note(date: made, passage: "Try the soap. Write to [address removed].", sourceTitle: "Issue 4")])
  }

  @Test func aMailSenderWithoutAnAddressIsStillDropped() async throws {
    let pieceID = try await addMail(treatment: .newsletter)
    try await addNote(
      passage: "A line", words: nil, source: .init(contentPieceID: pieceID, publisher: "Pat Example"))
    // The same note on a device that doesn't hold the piece can't show it isn't a sender.
    try await addNote(passage: "B line", words: nil, source: .init(contentPieceID: uuid(), publisher: "Pat Example"))

    let notes = try await export().notes
    #expect(notes.count == 2)
    #expect(notes.allSatisfy { $0.sourcePublisher == nil })
  }

  @Test func aWebNoteNamesItsPageAndAStandaloneNoteHasOnlyWords() async throws {
    try await addNote(
      passage: "invented soap", words: nil,
      source: .init(title: "Story", publisher: "example.com", url: address + "?utm_source=x#part"))
    try await addNote(passage: nil, words: "Standalone", source: .init())

    let notes = try await export().notes
    #expect(notes.contains(.init(
      date: made, passage: "invented soap", sourceTitle: "Story", sourcePublisher: "example.com",
      sourceURL: address)))
    #expect(notes.contains(.init(date: made, words: "Standalone")))
  }

  @Test(arguments: [
    "https://example.com/open?subscriber=abc", "https://pat:secret@example.com/a",
    "https://example.com/u/pat%40example.com", "file:///Users/someone/Library/thing.html",
    "mailto:pat@example.com", "x-cockpit://piece/1",
  ])
  func anAddressThatCouldNameSomeoneOrAPathIsLeftOut(url: String) {
    #expect(ChatExportText.webURL(url) == nil)
  }

  @Test(arguments: [
    ("See https://example.com/contact?to=pat%40example.com", "See https://example.com/contact?to=[address removed]"),
    ("to=pat%2540example.com", "to=[address removed]"),
    ("Draft at file:///private/var/mobile/Containers/draft.pdf", "Draft at [path removed]"),
    ("Saved (/Users/someone/Library/Application Support/x.txt)\nThen lunch", "Saved ([path removed]\nThen lunch"),
    ("~/Documents/list.txt", "[path removed]"),
    ("https://example.com/Library/Users/guide", "https://example.com/Library/Users/guide"),
    ("A profile: the writer's file on soap", "A profile: the writer's file on soap"),
  ])
  func textLosesAddressesAndLocalPaths(input: String, expected: String) {
    #expect(ChatExportText.scrubbed(input) == expected)
  }

  @Test func anAtSignInAPathIsNotAnEmailAddress() {
    #expect(ChatExportText.webURL("https://example.com/@writer/post") == "https://example.com/@writer/post")
  }

  // MARK: Finds

  @Test func onlyKeptAndSentFindsAreExported() async throws {
    let pieceID = try await addArticle()
    for state in [
      PendingFindState.pending, .confirmed, .referred, .handedOff, .onErrandList, .declined, .dismissed,
    ] {
      try await addFind(state.rawValue, on: pieceID, state: state)
    }
    let finds = try await export().finds
    #expect(finds.map(\.name) == ["confirmed", "onErrandList"])
    #expect(finds.map(\.details?.status) == [.kept, .onNewYorkList])
  }

  @Test func aFindOnADeliveredArticleCarriesItsDetails() async throws {
    let pieceID = try await addArticle()
    try await addFind("Soap", on: pieceID, descriptor: "A bar soap")

    let finds = try await export().finds
    expectNoDifference(
      finds,
      [CockpitChatExport.Find(name: "Soap", kind: "product", details: .init(
        status: .kept, descriptor: "A bar soap", sourceTitle: "Story", sourcePublisher: "Example Weekly",
        sourceURL: address))])
  }

  @Test(arguments: [EmailTreatment.personal, .transactional, nil])
  func aFindFromPrivateMailCarriesOnlyNameAndKind(treatment: EmailTreatment?) async throws {
    let pieceID = try await addMail(treatment: treatment)
    try await addFind("Soap", on: pieceID, descriptor: "From the message")

    let finds = try await export().finds
    expectNoDifference(finds, [CockpitChatExport.Find(name: "Soap", kind: "product")])
  }

  @Test func aFindFromANewsletterCarriesNoSenderOrLink() async throws {
    let pieceID = try await addMail(treatment: .newsletter)
    try await addFind("Soap", on: pieceID, descriptor: "A bar soap", url: "https://example.com/click/abc")

    let find = try #require(try await export().finds.first)
    expectNoDifference(
      find.details, .init(status: .kept, descriptor: "A bar soap", sourceTitle: "Subject"))
  }

  @Test func aFindWhosePieceThisDeviceDoesNotHoldCarriesOnlyNameAndKind() async throws {
    try await addFind("Soap", on: uuid(), descriptor: "Unknown origin", url: address)

    let finds = try await export().finds
    expectNoDifference(finds, [CockpitChatExport.Find(name: "Soap", kind: "product")])
  }

  @Test func aNoteWithheldOnAFindWithholdsItsDetails() async throws {
    let pieceID = try await addArticle()
    let findID = try await addFind("Soap", on: pieceID, descriptor: "Passage")
    try await addNote(passage: "Passage", words: nil, source: .init(excludesPassageFromExport: true), findID: findID)

    #expect(try await export().finds.first?.details == nil)
  }

  // MARK: Finds made in the browser

  @Test(arguments: [true, false], ["invented soap", ""])
  func aBrowserFindSharesDetailsOnlyWithANoteFromAPublicSession(isPrivate: Bool, selection: String) async throws {
    try await keepBrowserFind(isPrivate: isPrivate, selection: selection)

    let find = try #require(try await export().finds.first)
    #expect(find.name == "Soap")
    if !selection.isEmpty {
    if !selection.isEmpty {
      let note = try #require(try await database.read { db in try Note.all.fetchOne(db) })
      #expect(note.linkURL == address + "/linked-item")
    } else {
      #expect(try await database.read { db in try Note.all.fetchOne(db) } == nil)
    }
    } else {
      #expect(try await database.read { db in try Note.all.fetchOne(db) } == nil)
    }
    // A Find made with nothing selected has no note, so nothing shows where the browser was opened from.
    #expect((find.details != nil) == (!isPrivate && !selection.isEmpty))
    if isPrivate {
      let payload = try JSONEncoder().encode(await export())
      #expect(!String(decoding: payload, as: UTF8.self).contains("/linked-item"))
    }
  }

  @Test func oneWithheldNoteOutweighsAPublicOne() async throws {
    try await keepBrowserFind(isPrivate: false, selection: "public words")
    try await keepBrowserFind(isPrivate: true, selection: "private words")

    #expect(try await export().finds.first?.details == nil)
  }

  @Test func aPrivateNoteOnThePageWithholdsItsFinds() async throws {
    // A note made without keeping the page has no piece, only its address.
    try await addNote(
      passage: "seen", words: nil, source: .init(url: address + "#part", excludesPassageFromExport: true))
    try await keepBrowserFind(isPrivate: false, selection: "invented soap")

    #expect(try await export().finds.first?.details == nil)
  }

  @Test func aBrowserFindOnAnArticleAStreamDeliveredCarriesItsDetails() async throws {
    _ = try await addArticle()
    try await keepBrowserFind(isPrivate: false, selection: "")

    #expect(try await export().finds.first?.details?.sourceURL == address + "/linked-item")
  }

  // MARK: Personal Knowledge

  @Test func supersededAndRetiredClaimsAreLeftOut() async throws {
    let first = uuid(), second = uuid(), third = uuid()
    try await database.write { db in
      try PersonalKnowledgeOperations.teach(
        id: first, kind: .taste, claim: "Likes lavender soap", scope: nil, at: made, in: db)
      try PersonalKnowledgeOperations.teach(
        id: second, kind: .fact, claim: "Lives by the park", scope: nil, at: made, in: db)
      try PersonalKnowledgeOperations.correct(
        first, with: .init(kind: .taste, claim: "Likes cedar soap", scope: "bath"), id: third, at: made, in: db)
      try PersonalKnowledgeOperations.retire(second, in: db)
    }

    let knowledge = try await export().knowledge
    expectNoDifference(knowledge, [.init(kind: "taste", claim: "Likes cedar soap", scope: "bath", date: made)])
  }

  // MARK: The whole export

  @Test func noMailBodySenderOrAddressAppearsAnywhere() async throws {
    let pieceID = try await addMail(treatment: .personal)
    try await database.write { db in
      try NormalizedTextOperations.store("The whole private message body", for: pieceID, in: db)
    }
    try await addFind("Soap", on: pieceID, descriptor: "private passage")
    try await addNote(
      passage: "private passage", words: "Call pat@example.com",
      source: .init(contentPieceID: pieceID, title: "Subject", publisher: "Pat <pat@example.com>",
        excludesPassageFromExport: true))

    let text = String(decoding: try await export().encoded(), as: UTF8.self)
    for secret in ["message body", "private passage", "pat@example.com", "Pat <", "Subject", pieceID.uuidString] {
      #expect(!text.contains(secret), "\(secret)")
    }
  }

  // MARK: Helpers

  private func export() async throws -> CockpitChatExport {
    try await database.read { db in try ChatExportBuilder.build(in: db, generatedAt: made, device: "iPad") }
  }

  private func addNote(
    passage: String?, words: String?, source: NoteSource, findID: PendingFind.ID? = nil
  ) async throws {
    let id = uuid()
    let text = try #require(NoteText(passage: passage, words: words))
    try await database.write { db in
      try NoteOperations.add(text, source: source, findID: findID, id: id, at: made, in: db)
    }
  }

  private func addMail(treatment: EmailTreatment?) async throws -> ContentPiece.ID {
    let piece = ContentPiece(
      id: uuid(), kind: .email, title: "Subject", creator: "Pat <pat@example.com>",
      publisher: "Pat <pat@example.com>", emailTreatment: treatment, createdAt: made)
    try await insert(piece, transport: .gmail)
    return piece.id
  }

  /// A feed article a Stream delivered here, under the address's identity.
  private func addArticle() async throws -> ContentPiece.ID {
    let piece = ContentPiece(
      id: KeptPageOperations.pieceID(for: URL(string: address)!), kind: .article, title: "Story",
      publisher: "Example Weekly", canonicalURL: address, createdAt: made)
    try await insert(piece, transport: .rss)
    return piece.id
  }

  private func insert(_ piece: ContentPiece, transport: StreamTransport) async throws {
    let artifactID = uuid()
    try await database.write { db in
      try ContentPiece.insert { ContentPiece.Draft(piece) }.execute(db)
      try Artifact.insert {
        Artifact.Draft(Artifact(id: artifactID, transport: transport, acquiredAt: made, contentPieceID: piece.id))
      }.execute(db)
    }
  }

  @discardableResult
  private func addFind(
    _ name: String, on pieceID: ContentPiece.ID, descriptor: String = "", url: String? = nil,
    state: PendingFindState = .confirmed
  ) async throws -> PendingFind.ID {
    let find = PendingFind(
      id: uuid(), contentPieceID: pieceID, kind: "product", name: name, descriptor: descriptor,
      rationale: "Invented rationale", sourceURL: url, state: state)
    try await database.write { db in try PendingFind.insert { PendingFind.Draft(find) }.execute(db) }
    return find.id
  }

  private func keepBrowserFind(isPrivate: Bool, selection: String) async throws {
    let browser = BrowserModel(url: URL(string: address), excludesPassageFromExport: isPrivate)
    let page = BrowserPage(
      url: { URL(string: address) }, title: { "Story" },
      selection: { PageSelection(text: selection, links: [URL(string: address + "/linked-item")!]) }, dom: { storyHTML })
    await browser.keepFindTapped(page)
    guard case let .find(capture) = browser.sheet else {
      Issue.record("No Find form: \(browser.errorMessage ?? "")")
      return
    }
    #expect(await browser.saveFind(capture, name: "Soap", kind: "product", linkURL: capture.links.first?.absoluteString))
  }
}
