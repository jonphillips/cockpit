@testable import CockpitCore
import CustomDump
import Dependencies
import DependenciesTestSupport
import Foundation
import SQLiteData
import Testing

@Suite(.serialized, .dependencies {
  try $0.bootstrapDatabase()
  $0.date.now = Date(timeIntervalSince1970: 123)
  $0.uuid = .incrementing
})
@MainActor
struct MarkCardTests {
  @Dependency(\.defaultDatabase) var database

  private let pieceID = UUID(73_000)

  private func seed(treatment: EmailTreatment = .newsletter) async throws -> [ArticleMark.ID] {
    let pieceID = pieceID
    try await database.write { db in
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(
          id: pieceID, kind: .email, title: "Weekly", publisher: "Feed Me", canonicalURL: "https://feedme.example/issue",
          emailTreatment: treatment, createdAt: .distantPast))
      }.execute(db)
      try ArticleMarkOperations.begin(
        pieceID: pieceID, partsTotal: 1, wasCut: false, sourceKey: "s", model: "m", at: .distantPast, in: db)
      try ArticleMarkOperations.save(
        MarkUpPartResult(
          partIndex: 0,
          items: [
            MarkUpItem(
              name: "Cast Iron Pan", kind: .product, quotes: ["Cast Iron Pan", "the pan"], detail: "$40",
              why: "Lasts forever", linkNumber: 1, position: 0),
            MarkUpItem(name: "Noble Street", kind: .place, quotes: ["Noble Street"], position: 1),
            MarkUpItem(name: "Good Knife", kind: .product, quotes: ["good knife"], position: 2),
          ],
          dropped: 0, cost: 0.1, failure: nil),
        links: ["https://shop.example/pan"], pieceID: pieceID, in: db)
    }
    return try await database.read { db in
      try ArticleMark.where { $0.contentPieceID.eq(pieceID) }.order(by: \.position).fetchAll(db).map(\.id)
    }
  }

  private func decide(_ choice: MarkChoice, _ id: ArticleMark.ID) async throws {
    try await database.write { db in try ArticleMarkOperations.decide(choice, markID: id, in: db) }
  }

  private func mark(_ id: ArticleMark.ID) async throws -> ArticleMark {
    try await #require(database.read { db in try ArticleMark.find(id).fetchOne(db) })
  }

  private func finds() async throws -> [PendingFind] {
    try await database.read { db in try PendingFind.all.fetchAll(db) }
  }

  @Test("Want keeps a confirmed Find from the mark and writes no note")
  func want() async throws {
    let ids = try await seed()
    try await decide(.want, ids[0])
    let find = try #require(await finds().first)
    let got1 = try await finds().count
    expectNoDifference(got1, 1)
    expectNoDifference(find.name, "Cast Iron Pan")
    expectNoDifference(find.kind, "product")
    expectNoDifference(find.state, .confirmed)
    expectNoDifference(find.sourceURL, "https://shop.example/pan")
    expectNoDifference(find.descriptor, "$40. Lasts forever")
    expectNoDifference(find.hints, #"{"quote":"Cast Iron Pan"}"#)
    expectNoDifference(find.contentPieceID, pieceID)
    let notes = try await database.read { db in try Note.all.fetchCount(db) }
    expectNoDifference(notes, 0)
    let wanted = try await mark(ids[0])
    expectNoDifference(wanted.decision, .wanted)
    expectNoDifference(wanted.findID, find.id)
  }

  @Test("Wanting again takes it back, unless the Find was sent")
  func undo() async throws {
    let ids = try await seed()
    try await decide(.want, ids[0])
    try await decide(.want, ids[0])
    let got2 = try await finds().map(\.state)
    expectNoDifference(got2, [.dismissed])
    let got3 = try await mark(ids[0]).decision
    expectNoDifference(got3, .undecided)

    // Wanting it once more restores the same Find.
    try await decide(.want, ids[0])
    let got4 = try await finds().map(\.state)
    expectNoDifference(got4, [.confirmed])

    // A Find already sent stays.
    let find = try #require(await finds().first)
    try await database.write { db in try PendingFindOperations.refer(find.id, in: db) }
    try await decide(.want, ids[0])
    let got5 = try await finds().map(\.state)
    expectNoDifference(got5, [.referred])
    let got6 = try await mark(ids[0]).decision
    expectNoDifference(got6, .undecided)
  }

  @Test("Skip clears the mark, and skipping a wanted one takes the Want back")
  func skip() async throws {
    let ids = try await seed()
    try await decide(.skip, ids[1])
    let got7 = try await mark(ids[1]).decision
    expectNoDifference(got7, .skipped)
    let got8 = try await finds().count
    expectNoDifference(got8, 0)

    try await decide(.want, ids[0])
    try await decide(.skip, ids[0])
    let got9 = try await mark(ids[0]).decision
    expectNoDifference(got9, .skipped)
    let got10 = try await finds().map(\.state)
    expectNoDifference(got10, [.dismissed])

    // Skipping a skipped mark restores it.
    try await decide(.skip, ids[1])
    let got11 = try await mark(ids[1]).decision
    expectNoDifference(got11, .undecided)
  }

  @Test("Wanting something already kept by hand joins that Find")
  func join() async throws {
    let ids = try await seed()
    let pieceID = pieceID
    let kept = try await database.write { db in
      try NoteOperations.keepFind(
        name: "cast iron pan", kind: "Product", passage: "Cast Iron Pan",
        source: NoteSource(contentPieceID: pieceID), noteID: UUID(73_100), at: .distantPast, in: db)
    }
    try await decide(.want, ids[0])
    let got12 = try await finds().map(\.id)
    expectNoDifference(got12, [kept])
    let got13 = try await mark(ids[0]).findID
    expectNoDifference(got13, nil)
    // The note from keeping by hand is the only one.
    let got14 = try await database.read { db in try Note.all.fetchCount(db) }
    expectNoDifference(got14, 1)
    // Taking the Want back leaves what Jon kept himself.
    try await decide(.want, ids[0])
    let after = try await finds().map(\.state)
    expectNoDifference(after, [.confirmed])
  }

  @Test("A Find that has gained a note survives taking the Want back")
  func notedFind() async throws {
    let ids = try await seed()
    let pieceID = pieceID
    try await decide(.want, ids[0])
    _ = try await database.write { db in
      try NoteOperations.keepFind(
        name: "Cast Iron Pan", kind: "product", passage: "Cast Iron Pan",
        source: NoteSource(contentPieceID: pieceID), noteID: UUID(73_101), at: .distantPast, in: db)
    }
    try await decide(.want, ids[0])
    let states = try await finds().map(\.state)
    expectNoDifference(states, [.confirmed])
  }

  @Test("A tapped link stays with its card, whichever report comes first")
  func tappedLink() async throws {
    let ids = try await seed()
    let model = try await reader()
    let url = try #require(URL(string: "https://elsewhere.example/knife"))
    model.markTapped(index: 1, rect: .zero)
    model.markTapped(index: 1, rect: .zero, link: url)
    expectNoDifference(model.markCard, MarkCard(markID: ids[1], rect: .zero, link: url))
    model.closeMarkCard()
    model.markTapped(index: 1, rect: .zero, link: url)
    model.markTapped(index: 1, rect: .zero)
    expectNoDifference(model.markCard?.link, url)
  }

  @Test("The disposition barrier treats a wanted Find like one kept by hand")
  func barrier() async throws {
    let ids = try await seed(treatment: .offer)
    func candidates() async throws -> [ContentPiece.ID] {
      try await database.read { db in try GmailDispositionPolicyOperations.candidatePieceIDs(for: .offerWithFind, in: db) }
    }
    let got15 = try await candidates()
    expectNoDifference(got15, [])
    try await decide(.want, ids[0])
    let got16 = try await candidates()
    expectNoDifference(got16, [pieceID])
    try await decide(.want, ids[0])
    let got17 = try await candidates()
    expectNoDifference(got17, [])
  }

  private func reader() async throws -> ContentPieceReaderModel {
    let model = ContentPieceReaderModel(contentPieceID: pieceID)
    try await model.$content.load()
    await model.loadMarkUp()
    return model
  }

  @Test("A tap on a painted mark opens its card once, and a decision closes it")
  func card() async throws {
    let ids = try await seed()
    let model = try await reader()
    expectNoDifference(model.paintedMarks.map(\.id), ids)
    let rect = CGRect(x: 10, y: 20, width: 30, height: 12)
    model.markTapped(index: 1, rect: rect)
    expectNoDifference(model.markCard, MarkCard(markID: ids[1], rect: rect))
    model.markTapped(index: 1, rect: .zero)
    expectNoDifference(model.markCard?.rect, rect)
    model.markTapped(index: 9, rect: .zero)
    expectNoDifference(model.markCard?.markID, ids[1])

    await model.decideMark(.want, id: ids[1])
    #expect(model.markCard == nil)
    expectNoDifference(model.marks.first { $0.id == ids[1] }?.decision, .wanted)
    expectNoDifference(model.markDecisions, ["undecided", "wanted", "undecided"])
  }

  @Test("Skipped marks leave the page until Show Skipped brings them back")
  func showSkipped() async throws {
    let ids = try await seed()
    let model = try await reader()
    await model.decideMark(.skip, id: ids[0])
    expectNoDifference(model.markDecisions, ["hidden", "undecided", "undecided"])
    #expect(model.hasSkippedMarks)
    model.showsSkippedMarks = true
    expectNoDifference(model.markDecisions, ["skipped", "undecided", "undecided"])
  }

  @Test("The bar counts marks and wants, and steps through them")
  func bar() async throws {
    let ids = try await seed()
    let model = try await reader()
    expectNoDifference(model.markBarText, "3 marked")
    await model.decideMark(.want, id: ids[0])
    await model.decideMark(.skip, id: ids[2])
    expectNoDifference(model.markBarText, "2 marked · 1 wanted")
    // The skipped third mark isn't on the page, so it isn't a stop.
    for expected in [0, 1, 0] {
      model.stepMark(1)
      expectNoDifference(model.markFocus?.index, expected)
    }
    model.stepMark(-1)
    expectNoDifference(model.markFocus?.index, 1)
    model.showsSkippedMarks = true
    model.stepMark(1)
    expectNoDifference(model.markFocus?.index, 2)
  }
}
