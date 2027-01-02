@testable import CockpitCore
import ChatAccessKit
import CustomDump
import Dependencies
import DependenciesTestSupport
import Foundation
import LLMClientKit
import SQLiteData
import Testing

private let staged = Date(timeIntervalSince1970: 500)

private func results(_ references: [String], how: String = "in stock") -> String {
  let entries = references.map {
    #"{"ref":"\#($0)","how":"\#(how)","shop":"Example Hardware","address":"12 Example St, New York","url":"https://hardware.example/pan","price":"$38"}"#
  }
  return "CK-FINDS v1\n{\"results\":[\(entries.joined(separator: ","))]}"
}


struct ContractCase: Sendable, CustomTestStringConvertible {
  let text: String
  let expected: FindChatResults.Failure
  var testDescription: String { expected.errorDescription ?? "" }
}

private func bad(_ body: String, _ expected: FindChatResults.Failure) -> ContractCase {
  ContractCase(text: "CK-FINDS v1\n" + body, expected: expected)
}

let contractCases: [ContractCase] = [
  ContractCase(text: "", expected: .missingMarker),
  ContractCase(text: "F-ABC123 in stock", expected: .missingMarker),
  ContractCase(text: "CK-FINDS v2\n{}", expected: .otherVersion("CK-FINDS v2")),
  bad("not json", .notJSON),
  bad(#"{"results":[]}"#, .noResults),
  bad(#"{"results":[{"ref":"F-ABC123","how":"in stock"}]}"#, .missingField(reference: "F-ABC123", field: "shop")),
  bad(#"{"results":[{"ref":"F-ABC123","how":"maybe","shop":"X"}]}"#, .unknownHow(reference: "F-ABC123", value: "maybe")),
  bad(#"{"results":[{"ref":"F-ABC123","how":"a guess","shop":"X","url":"javascript:alert(1)"}]}"#, .badURL(reference: "F-ABC123")),
  bad(
    #"{"results":[{"ref":"F-ABC123","how":"a guess","shop":"X"},{"ref":"f-abc123","how":"a guess","shop":"Y"}]}"#,
    .duplicate(reference: "F-ABC123")),
]

@Suite(.serialized, .dependencies {
  try $0.bootstrapDatabase()
  $0.date.now = Date(timeIntervalSince1970: 123)
  $0.uuid = .incrementing
})
@MainActor
struct FindChatTests {
  @Dependency(\.defaultDatabase) var database

  private let pieceID = UUID(74_000)

  /// Three marks on one newsletter: a product and a place wanted, a knife left alone. Invented names.
  private func seed(treatment: EmailTreatment = .newsletter) async throws -> [PendingFind.ID] {
    let pieceID = pieceID
    try await database.write { db in
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(
          id: pieceID, kind: .email, title: "Weekly Picks", publisher: "Feed Me", canonicalURL: "https://feedme.example/issue",
          emailTreatment: treatment, createdAt: .distantPast))
      }.execute(db)
      try ArticleMarkOperations.begin(
        pieceID: pieceID, partsTotal: 1, wasCut: false, sourceKey: "s", model: "m", at: .distantPast, in: db)
      try ArticleMarkOperations.save(
        MarkUpPartResult(
          partIndex: 0,
          items: [
            MarkUpItem(name: "Cast Iron Pan", kind: .product, quotes: ["Cast Iron Pan"], detail: "$40", linkNumber: 1, position: 0),
            MarkUpItem(name: "Noble Street Bakery", kind: .place, quotes: ["Noble Street"], position: 1),
            MarkUpItem(name: "Good Knife", kind: .product, quotes: ["good knife"], position: 2),
          ],
          dropped: 0, cost: 0.1, failure: nil),
        links: ["https://shop.example/pan"], pieceID: pieceID, in: db)
    }
    let marks = try await database.read { db in
      try ArticleMark.where { $0.contentPieceID.eq(pieceID) }.order(by: \.position).fetchAll(db)
    }
    for mark in marks.prefix(2) {
      try await database.write { db in try ArticleMarkOperations.decide(.want, markID: mark.id, in: db) }
    }
    return try await database.read { db in try FindChatOperations.wantedFindIDs(pieceID: pieceID, in: db) }
  }

  private func handOff(_ ids: [PendingFind.ID]) async throws -> FindChatHandoffText {
    try await database.write { db in try FindChatOperations.handOff(ids, at: staged, in: db) }
  }

  private func find(_ id: PendingFind.ID) async throws -> PendingFind {
    try await #require(database.read { db in try PendingFind.find(id).fetchOne(db) })
  }

  // MARK: Out

  @Test("Only the Finds Jon wanted are handed off, with a reference, quote and source")
  func handedOffText() async throws {
    let ids = try await seed()
    expectNoDifference(ids.count, 2)
    let out = try await handOff(ids)
    expectNoDifference(out.references.count, 2)
    for reference in out.references { #expect(out.text.contains(reference)) }
    #expect(out.text.contains("Cast Iron Pan (product)"))
    #expect(out.text.contains("Noble Street Bakery (place)"))
    #expect(out.text.contains("\u{201C}Cast Iron Pan\u{201D}"))
    #expect(out.text.contains("Source: Weekly Picks"))
    #expect(!out.text.contains("Good Knife"))
    #expect(out.text.contains("New York"))
    #expect(out.text.contains("in stock"))
    #expect(out.text.contains("sold there"))
    #expect(out.text.contains("a guess"))
    #expect(out.text.contains("Bright Lights"))
    #expect(out.text.contains("Galavant"))
    #expect(out.text.contains("stage_find_results"))
    #expect(out.text.contains(FindChatResults.marker))
    let recorded = try await database.read { db in try FindChatOperations.handedOffReferences(in: db) }
    expectNoDifference(recorded, out.references.sorted())
  }

  @Test("A link taken from mail never leaves")
  func mailLinkWithheld() async throws {
    let out = try await handOff(try await seed())
    #expect(!out.text.contains("shop.example"))
    #expect(!out.text.contains("feedme.example"))
    #expect(!out.text.contains("Feed Me"))
  }

  @Test("A Find the chat export withholds goes with its name and kind only")
  func withheld() async throws {
    let ids = try await seed(treatment: .personal)
    let out = try await handOff(ids)
    #expect(out.text.contains("Cast Iron Pan (product)"))
    #expect(!out.text.contains("Quote:"))
    #expect(!out.text.contains("Weekly Picks"))
    #expect(!out.text.contains("Link:"))
  }

  @Test("A Find that isn't kept isn't handed off")
  func notWanted() async throws {
    let ids = try await seed()
    try await database.write { db in try PendingFindOperations.unconfirm(ids[0], in: db) }
    let out = try await handOff(ids)
    expectNoDifference(out.references, [FindChatOperations.reference(for: ids[1])])
    try await database.write { db in try PendingFindOperations.unconfirm(ids[1], in: db) }
    await #expect(throws: FindChatOperations.Failure.nothingWanted) { _ = try await handOff(ids) }
  }

  @Test("The reader's Hand Off takes the wanted marks, a Find kept by hand included")
  func readerHandOff() async throws {
    let ids = try await seed()
    let model = ContentPieceReaderModel(contentPieceID: pieceID)
    await model.loadMarkUp()
    #expect(model.hasWantedMarks)
    await model.handOffWanted()
    expectNoDifference(model.chatShare?.count, ids.count)
  }

  @Test("The export carries a reference only for a handed-off Find")
  func exportReference() async throws {
    let ids = try await seed()
    let before = try await database.read { db in try ChatExportBuilder.build(in: db, generatedAt: staged, device: "iPad") }
    #expect(before.finds.allSatisfy { $0.reference == nil })
    _ = try await handOff([ids[0]])
    let after = try await database.read { db in try ChatExportBuilder.build(in: db, generatedAt: staged, device: "iPad") }
    expectNoDifference(after.finds.compactMap(\.reference), [FindChatOperations.reference(for: ids[0])])
    let decoded = try CockpitChatExport.decode(after.encoded())
    expectNoDifference(decoded, after)
  }

  // MARK: The contract

  @Test(arguments: contractCases)
  func contractErrors(_ example: ContractCase) {
    #expect(throws: example.expected) { try FindChatResults.decode(example.text) }
  }

  @Test("Every error says what to fix, and a code fence is forgiven")
  func contractMessagesAndFences() throws {
    let fenced = "```\n" + results(["f-abc123"]) + "\n```"
    let decoded = try FindChatResults.decode(fenced)
    expectNoDifference(decoded.answers, [
      .init(reference: "F-ABC123", how: .inStock, shop: "Example Hardware", address: "12 Example St, New York",
        url: "https://hardware.example/pan", price: "$38")
    ])
    let unknown = FindChatResults.Failure.unknownReferences(["F-000000"], known: ["F-ABC123"])
    #expect(unknown.errorDescription?.contains("F-ABC123") == true)
    #expect(FindChatResults.Failure.unknownHow(reference: "F-1", value: "x").errorDescription?.contains("a guess") == true)
    #expect(throws: FindChatResults.Failure.unknownReferences(["F-ABC123"], known: [])) {
      try decoded.validate(known: [])
    }
  }

  @Test("An answer for a reference never handed off is an error and changes nothing")
  func unknownReference() async throws {
    let ids = try await seed()
    let out = try await handOff([ids[0]])
    let text = results([out.references[0], "F-ZZZZZZ"])
    let parsed = try FindChatResults.decode(text)
    await #expect(throws: FindChatResults.Failure.unknownReferences(["F-ZZZZZZ"], known: out.references)) {
      try await database.write { db in try FindChatOperations.stage(parsed, at: staged, in: db) }
    }
    let count = try await database.read { db in try FindChatAnswer.all.fetchCount(db) }
    expectNoDifference(count, 0)
  }

  // MARK: Back

  @Test("Nothing to paste says so, and a thrown-away answer is reported")
  func nothingAndNonsense() async throws {
    let model = PendingFindListModel()
    await model.pasteChatResults(nil)
    expectNoDifference(model.errorMessage, "There's nothing to paste.")

    let inbox = withDependencies {
      $0.findChatInboxFileClient = ChatInboxFileClient(
        read: { _ in "not an answer" }, claim: { _, _, _ in }, maintain: { _, _, _ in })
    } operation: {
      FindChatInbox()
    }
    await inbox.take(
      URL(fileURLWithPath: "/tmp/inbox/bad.ckfinds"),
      in: ChatAccessFolder(containerURL: URL(fileURLWithPath: "/tmp/inbox"), isDevelopment: true))
    expectNoDifference(inbox.notice, "An answer from a chat wasn't in Cockpit's format, so it was cleared.")
  }

  @Test("Paste and the inbox give the same answers")
  func pasteAndToolAgree() async throws {
    let ids = try await seed()
    let out = try await handOff(ids)
    let text = results(out.references, how: "sold there")

    let model = PendingFindListModel()
    await model.pasteChatResults(text)
    expectNoDifference(model.errorMessage, nil)
    let pasted = try await database.read { db in try FindChatAnswer.all.order { $0.findID }.fetchAll(db) }
    expectNoDifference(pasted.count, 2)
    try await database.write { db in try FindChatAnswer.delete().execute(db) }

    let claimed = LockIsolated<[URL]>([])
    let inbox = withDependencies {
      $0.findChatInboxFileClient = ChatInboxFileClient(
        read: { _ in text }, claim: { _, url, _ in claimed.withValue { $0.append(url) } }, maintain: { _, _, _ in })
      $0.date.now = Date(timeIntervalSince1970: 123)
    } operation: { FindChatInbox() }
    let file = URL(fileURLWithPath: "/tmp/inbox/20270102T100000Z-find-results.ckfinds")
    await inbox.take(file, in: ChatAccessFolder(containerURL: URL(fileURLWithPath: "/tmp/inbox"), isDevelopment: true))
    let viaTool = try await database.read { db in try FindChatAnswer.all.order { $0.findID }.fetchAll(db) }
    expectNoDifference(viaTool.map(\.findID), pasted.map(\.findID))
    expectNoDifference(viaTool.map(\.shop), pasted.map(\.shop))
    expectNoDifference(viaTool.map(\.how), pasted.map(\.how))
    expectNoDifference(claimed.value, [file])
  }

  @Test("A file for a Find this device never handed off stays in the inbox")
  func fileForAnotherDevice() async throws {
    _ = try await seed()
    let claimed = LockIsolated<[URL]>([])
    let inbox = withDependencies {
      $0.findChatInboxFileClient = ChatInboxFileClient(
        read: { _ in results(["F-ABC123"]) }, claim: { _, url, _ in claimed.withValue { $0.append(url) } },
        maintain: { _, _, _ in })
    } operation: { FindChatInbox() }
    await inbox.take(
      URL(fileURLWithPath: "/tmp/inbox/a.ckfinds"),
      in: ChatAccessFolder(containerURL: URL(fileURLWithPath: "/tmp/inbox"), isDevelopment: true))
    #expect(claimed.value.isEmpty)
    let count = try await database.read { db in try FindChatAnswer.all.fetchCount(db) }
    expectNoDifference(count, 0)
  }

  @Test("A staged answer replaces an earlier one, and waits for Jon")
  func stagingChangesNoFind() async throws {
    let ids = try await seed()
    let out = try await handOff([ids[0]])
    let before = try await find(ids[0])
    let model = PendingFindListModel()
    await model.pasteChatResults(results(out.references, how: "a guess"))
    await model.pasteChatResults(results(out.references, how: "in stock"))
    let answers = try await database.read { db in try FindChatAnswer.all.fetchAll(db) }
    expectNoDifference(answers.map(\.how), [.inStock])
    let after = try await find(ids[0])
    expectNoDifference(after, before)
  }

  @Test("Accept stores the shop in the Find's hints and keeps the quote; Dismiss stores nothing")
  func acceptAndDismiss() async throws {
    let ids = try await seed()
    let out = try await handOff(ids)
    let model = PendingFindListModel()
    await model.pasteChatResults(results(out.references, how: "sold there"))

    await model.acceptChatAnswer(ids[0])
    let accepted = try await find(ids[0])
    let hints = try #require(accepted.hints.flatMap {
      try? JSONDecoder().decode([String: String].self, from: Data($0.utf8))
    })
    expectNoDifference(hints, [
      "quote": "Cast Iron Pan", "shop": "Example Hardware", "shopAddress": "12 Example St, New York",
      "shopURL": "https://hardware.example/pan", "price": "$38", "howSure": "sold there",
    ])
    expectNoDifference(accepted.state, .confirmed)

    await model.dismissChatAnswer(ids[1])
    let dismissed = try await find(ids[1])
    #expect(dismissed.hints?.contains("shop") == false)
    let left = try await database.read { db in try FindChatAnswer.all.fetchCount(db) }
    expectNoDifference(left, 0)
    await model.acceptChatAnswer(ids[0])
    #expect(model.errorMessage != nil)
  }

  @Test("The New York list reminder carries the shop and address")
  func reminderText() async throws {
    let ids = try await seed()
    let out = try await handOff([ids[0]])
    let model = PendingFindListModel()
    await model.pasteChatResults(results(out.references))
    await model.acceptChatAnswer(ids[0])
    let reminder = NewYorkReminder(find: try await find(ids[0]), sourceTitle: "Weekly Picks")
    #expect(reminder.notes.contains("Example Hardware, 12 Example St, New York"))
    #expect(reminder.notes.contains("$38"))
    #expect(reminder.notes.hasPrefix("Example Hardware"))
    let plain = NewYorkReminder(find: try await find(ids[1]), sourceTitle: "Weekly Picks")
    #expect(!plain.notes.contains("Example Hardware"))
  }

  @Test("Two Finds whose identities start alike get different references")
  func referencesDoNotCollide() async throws {
    _ = try await seed()
    let pieceID = pieceID
    let first = UUID(uuidString: "ABC12300-0000-0000-0000-000000000001")!
    let second = UUID(uuidString: "ABC12300-0000-0000-0000-000000000002")!
    try await database.write { db in
      for (id, name) in [(first, "Linen Apron"), (second, "Wool Hat")] {
        try PendingFind.insert {
          PendingFind.Draft(PendingFind(
            id: id, contentPieceID: pieceID, kind: "product", name: name, descriptor: "", rationale: "", state: .confirmed))
        }.execute(db)
      }
    }
    let out = try await handOff([first, second])
    expectNoDifference(Set(out.references).count, 2)
    let text = results(out.references)
    let parsed = try FindChatResults.decode(text)
    try await database.write { db in try FindChatOperations.stage(parsed, at: staged, in: db) }
    let answers = try await database.read { db in try FindChatAnswer.all.fetchAll(db) }
    expectNoDifference(Set(answers.map(\.findID)), [first, second])
  }

  @Test("Accept and Dismiss act only on the answer Jon saw")
  func staleTap() async throws {
    let ids = try await seed()
    let out = try await handOff([ids[0]])
    let model = PendingFindListModel()
    await model.pasteChatResults(results(out.references, how: "a guess"))
    let seen = try #require(await database.read { db in try FindChatAnswer.find(ids[0]).fetchOne(db) }).stagedAt
    try await database.write { db in
      try FindChatAnswer.find(ids[0]).update { $0.stagedAt = #bind(seen.addingTimeInterval(60)) }.execute(db)
    }
    await model.acceptChatAnswer(ids[0], stagedAt: seen)
    #expect(model.errorMessage?.contains("newer answer") == true)
    await model.dismissChatAnswer(ids[0], stagedAt: seen)
    let still = try await database.read { db in try FindChatAnswer.all.fetchCount(db) }
    expectNoDifference(still, 1)
    let unchanged = try await find(ids[0])
    #expect(unchanged.hints?.contains("shop") == false)
  }

  @Test("An accepted shop isn't completed from another proposal")
  func shopStaysTogether() {
    let kept = #"{"shop":"Shop A","howSure":"a guess"}"#
    let merged = FindChatHints.keeping(
      from: kept, in: ["shop": .string("Shop B"), "shopAddress": .string("9 Other St"), "brand": .string("Lodge")])
    expectNoDifference(merged["shop"], .string("Shop A"))
    expectNoDifference(merged["shopAddress"], nil)
    expectNoDifference(merged["brand"], .string("Lodge"))
    expectNoDifference(FindChatHints.keeping(from: nil, in: ["shop": .string("Shop B")])["shop"], .string("Shop B"))
  }

  @Test("Hand Off takes the Find that Want joined, and a kept passage is the quote")
  func joinedFindAndKeptPassage() async throws {
    let pieceID = pieceID
    try await database.write { db in
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(
          id: pieceID, kind: .email, title: "Weekly Picks", publisher: "Feed Me", emailTreatment: .newsletter, createdAt: .distantPast))
      }.execute(db)
      // Two Finds kept by hand with the same name: one on another link, one on the product's link.
      for link in ["https://other.example/pan", "https://shop.example/pan"] {
        try PendingFind.insert {
          PendingFind.Draft(PendingFind(
            id: PendingFindOperations.id(kind: "product", name: "Cast Iron Pan", sourceURL: link, for: pieceID),
            contentPieceID: pieceID, kind: "product", name: "Cast Iron Pan", descriptor: "", rationale: "",
            sourceURL: link, state: .confirmed))
        }.execute(db)
      }
      try ArticleMarkOperations.begin(
        pieceID: pieceID, partsTotal: 1, wasCut: false, sourceKey: "s", model: "m", at: .distantPast, in: db)
      try ArticleMarkOperations.save(
        MarkUpPartResult(
          partIndex: 0,
          items: [MarkUpItem(name: "Cast Iron Pan", kind: .product, quotes: ["Cast Iron Pan"], linkNumber: 1, position: 0)],
          dropped: 0, cost: 0, failure: nil),
        links: ["https://shop.example/pan"], pieceID: pieceID, in: db)
    }
    let mark = try #require(await database.read { db in try ArticleMark.all.fetchOne(db) })
    try await database.write { db in try ArticleMarkOperations.decide(.want, markID: mark.id, in: db) }
    let wanted = try await database.read { db in try FindChatOperations.wantedFindIDs(pieceID: pieceID, in: db) }
    let expected = PendingFindOperations.id(
      kind: "product", name: "Cast Iron Pan", sourceURL: "https://shop.example/pan", for: pieceID)
    expectNoDifference(wanted, [expected])

    let apron = PendingFindOperations.id(kind: "product", name: "Linen Apron", sourceURL: nil, for: pieceID)
    try await database.write { db in
      try PendingFind.insert {
        PendingFind.Draft(PendingFind(
          id: apron, contentPieceID: pieceID, kind: "product", name: "Linen Apron", descriptor: "", rationale: "", state: .confirmed))
      }.execute(db)
      try NoteOperations.add(
        try #require(NoteText(passage: "A seasoned pan, thirty dollars.", words: nil)),
        source: .init(contentPieceID: pieceID, title: "Weekly Picks"), findID: apron,
        id: UUID(74_200), at: .distantPast, in: db)
    }
    let out = try await handOff([apron])
    #expect(out.text.contains("A seasoned pan, thirty dollars."))
  }

  @Test("The shop survives the Find being composed again")
  func hintsSurviveRecomposition() async throws {
    let judged = try JSONDecoder().decode(
      [JudgmentFind].self,
      from: Data(#"[{"kind":"product","name":"Lodge Pan","descriptor":"d","rationale":"r","sourceURL":null,"hints":{"brand":"Lodge"}}]"#.utf8))
    let pieceID = pieceID
    try await database.write { db in
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(
          id: pieceID, kind: .email, title: "Weekly Picks", publisher: "Feed Me", emailTreatment: .newsletter, createdAt: .distantPast))
      }.execute(db)
      try PendingFindOperations.persist(judged, for: pieceID, in: db)
    }
    let id = PendingFindOperations.id(kind: "product", name: "Lodge Pan", sourceURL: nil, for: pieceID)
    try await database.write { db in try PendingFindOperations.confirm(id, in: db) }
    let out = try await handOff([id])
    let model = PendingFindListModel()
    await model.pasteChatResults(results(out.references))
    await model.acceptChatAnswer(id)

    let again = try JSONDecoder().decode(
      [JudgmentFind].self,
      from: Data(#"[{"kind":"product","name":"Lodge Pan","descriptor":"d2","rationale":"r","sourceURL":null,"hints":{"brand":"Lodge Cast Iron"}}]"#.utf8))
    try await database.write { db in try PendingFindOperations.persist(again, for: pieceID, in: db) }
    let kept = try await find(id)
    let hints = try #require(kept.hints.flatMap { try? JSONDecoder().decode([String: String].self, from: Data($0.utf8)) })
    expectNoDifference(hints["brand"], "Lodge Cast Iron")
    expectNoDifference(hints["shop"], "Example Hardware")
    expectNoDifference(hints["shopAddress"], "12 Example St, New York")
    expectNoDifference(kept.descriptor, "d2")
  }
}

@Suite(.serialized, .dependencies { try $0.bootstrapDatabase() })
struct FindChatSyncTests {
  @Dependency(\.defaultDatabase) var database
  @Dependency(\.defaultSyncEngine) var engine

  @Test("Neither table syncs")
  func notSynced() async throws {
    let id = UUID(74_100)
    try await database.write { db in
      try FindChatHandoff.insert { FindChatHandoff(findID: id, reference: "F-ABC123", handedOffAt: .distantPast) }.execute(db)
      try FindChatAnswer.insert {
        FindChatAnswer(findID: id, reference: "F-ABC123", stagedAt: .distantPast, how: .aGuess, shop: "Shop", address: nil, url: nil, price: nil)
      }.execute(db)
    }
    try await engine.start()
    try await engine.sendChanges()
    let types = try await database.read { db in try SyncMetadata.fetchAll(db).map(\.recordType) }
    #expect(!types.contains { $0.hasPrefix("findChat") })
    engine.stop()
  }
}
