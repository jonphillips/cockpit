@testable import CockpitCore
import CustomDump
import Dependencies
import DependenciesTestSupport
import Foundation
import LLMClientKit
import SQLiteData
import Testing

private let newsletterHTML = """
<html><head><style>p { color: red }</style><title>Ignore me</title></head><body>
<h2>Eat</h2>
<p>Try the <a href="https://shop.example/pan">Cast Iron Pan</a> &amp; a <b>good</b>
 knife.</p>
<p>Also <a href="https://shop.example/pan">the pan</a> again, and <a href="mailto:a@b.c">mail</a>.</p>
<script>alert(1)</script>
<h2>Drink</h2><p>Sip Grüner Veltliner.</p>
</body></html>
"""

struct MarkUpTextTests {
  @Test("Block text keeps order, collapses whitespace, and numbers links")
  func numbering() {
    let article = MarkUpArticle(html: newsletterHTML)
    expectNoDifference(article.blocks.map(\.text), [
      "Eat",
      "Try the Cast Iron Pan⟦1⟧ & a good knife.",
      "Also the pan⟦1⟧ again, and mail.",
      "Drink",
      "Sip Grüner Veltliner.",
    ])
    expectNoDifference(article.blocks.map(\.isHeading), [true, false, false, true, false])
    expectNoDifference(article.links, ["https://shop.example/pan"])
  }

  @Test("Words touching a link read as they do on the page")
  func linkSpacing() {
    let html = #"<p>See <a href="https://x.example/a">Oasis</a>, <a href="https://x.example/b"> Dr. Tung</a>’s and more.</p>"#
    expectNoDifference(MarkUpArticle(html: html).blocks.map(\.text), ["See Oasis⟦1⟧, Dr. Tung⟦2⟧’s and more."])
  }

  @Test("Parts split at block boundaries, carry the last heading, and stop at the limit")
  func parts() {
    let blocks = (0..<10).map { _ in MarkUpArticle.Block(text: String(repeating: "word ", count: 20), isHeading: false) }
    let article = MarkUpArticle(
      blocks: [.init(text: "Intro", isHeading: true)] + blocks, links: [])
    let (parts, wasCut) = article.parts(partSize: 250, limit: 100_000)
    #expect(parts.count > 1)
    #expect(!wasCut)
    #expect(parts.first?.heading == nil)
    expectNoDifference(parts.last?.heading, "Intro")
    let cut = article.parts(partSize: 250, limit: 300)
    #expect(cut.wasCut)
    #expect(cut.parts.map { $0.text.count }.reduce(0, +) < article.characterCount)
  }
}

struct MarkUpCheckTests {
  private let part = MarkUpPart(
    index: 0, heading: nil, text: "Try the Cast Iron Pan⟦1⟧ and   a good knife. Sip Grüner Veltliner.")

  @Test("A quote must occur in the part and a link number must exist")
  func validation() throws {
    let json = """
    {"items":[
     {"quote":"Cast Iron Pan","kind":"product","link":1},
     {"quote":"Invented Thing","kind":"product"},
     {"quote":"good knife","kind":"product","link":9},
     {"quote":"grüner veltliner","kind":"other","name":"Grüner Veltliner"}
    ]}
    """
    let result = try #require(MarkUpEngine.check(json, in: part, linkCount: 1))
    expectNoDifference(result.items.map(\.name), ["Cast Iron Pan", "Grüner Veltliner"])
    expectNoDifference(result.items.first?.linkNumber, 1)
    expectNoDifference(result.dropped, 2)
  }

  @Test("Output cut off at the limit keeps its complete items")
  func truncated() throws {
    let json = #"{"items":[{"quote":"Cast Iron Pan","kind":"product"},{"quote":"good kn"#
    let result = try #require(MarkUpEngine.check(json, in: part, linkCount: 0))
    expectNoDifference(result.items.map(\.name), ["Cast Iron Pan"])
    #expect(MarkUpEngine.check("I can't help with that.", in: part, linkCount: 0) == nil)
  }

  @Test("The same kind and name twice is one item with both quotes")
  func merging() {
    let one = MarkUpItem(name: "Cast Iron Pan", kind: .product, quotes: ["Cast Iron Pan"], position: 1)
    let two = MarkUpItem(
      name: "cast-iron pan", kind: .product, quotes: ["the pan"], detail: "Lodge", position: 2)
    let other = MarkUpItem(name: "Cast Iron Pan", kind: .recipe, quotes: ["pan"], position: 3)
    let merged = MarkUpEngine.merged([two, one, other])
    expectNoDifference(merged.count, 2)
    expectNoDifference(merged[0].quotes, ["Cast Iron Pan", "the pan"])
    #expect(MarkUpEngine.merged([one, one])[0].quotes == ["Cast Iron Pan", "Cast Iron Pan"])
    expectNoDifference(merged[0].detail, "Lodge")
  }
}

private actor Calls {
  var count = 0
  var prompts: [String] = []
  var tiers: [ModelTier] = []
  func record(_ request: ModelRequest) {
    count += 1
    prompts.append(request.messages.last?.text ?? "")
    tiers.append(request.tier)
  }
}

@Suite(.dependencies {
  try $0.bootstrapDatabase()
  $0.date.now = Date(timeIntervalSince1970: 123)
  $0.uuid = .incrementing
})
@MainActor
struct MarkUpReaderTests {
  @Dependency(\.defaultDatabase) var database

  private func insertEmail(_ id: UUID, treatment: EmailTreatment?, html: String = newsletterHTML) async throws {
    try await database.write { db in
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(
          id: id, kind: .email, title: "Weekly", creator: "Feed Me <me@example.com>", publisher: "Feed Me",
          emailTreatment: treatment, createdAt: .distantPast))
      }.execute(db)
      try Artifact.insert {
        Artifact.Draft(Artifact(
          id: UUID(id.hashValue & 0xFFFF + 70_000), transport: .gmail, acquiredAt: .distantPast,
          rawSourceText: html, contentPieceID: id))
      }.execute(db)
    }
  }

  private func reply(_ items: String) -> StubModelClient {
    StubModelClient { _ in
      ModelResponse(text: items, usage: ModelUsage(inputTokens: 1_000_000, outputTokens: 100_000))
    }
  }

  @Test("Mark Up is offered for newsletter, offer and grab-bag mail, never personal, transactional or unclassified")
  func offered() async throws {
    let cases: [(EmailTreatment?, Bool)] = [
      (.newsletter, true), (.offer, true), (.grabBag, true), (.personal, false), (.transactional, false),
      (nil, false),
    ]
    for (offset, (treatment, expected)) in cases.enumerated() {
      let id = UUID(71_000 + offset)
      try await insertEmail(id, treatment: treatment)
      let model = ContentPieceReaderModel(contentPieceID: id)
      try await model.$content.load()
      #expect(model.offersMarkUp == expected, "\(String(describing: treatment))")
    }
  }

  @Test("With no Anthropic key it says so and never calls a model")
  func noKey() async throws {
    let id = UUID(71_100)
    try await insertEmail(id, treatment: .newsletter)
    let calls = Calls()
    let model = withDependencies {
      $0.apiKeyStore = .testValue
      $0.markUpModelClient = StubModelClient { request in
        await calls.record(request)
        return ModelResponse(text: #"{"items":[]}"#)
      }
    } operation: { ContentPieceReaderModel(contentPieceID: id) }
    try await model.$content.load()
    await model.markUp()
    #expect(model.errorMessage?.contains("Anthropic key") == true)
    #expect(await calls.count == 0)
    #expect(model.markUpRun == nil)
  }

  @Test("A run sends the text with numbered links, records cost, and Mark Up Again keeps decisions")
  func runAndRerun() async throws {
    let id = UUID(71_200)
    try await insertEmail(id, treatment: .newsletter)
    let calls = Calls(), runs = MarkUpRuns()
    let keys = APIKeyStore.testValue
    keys.setKey("k", for: .anthropic)
    let model = withDependencies {
      $0.apiKeyStore = keys
      $0.markUpModelClient = StubModelClient { request in
        await calls.record(request)
        return ModelResponse(
          text: #"{"items":[{"quote":"Cast Iron Pan","kind":"product","link":1},{"quote":"Grüner Veltliner","kind":"other"}]}"#,
          usage: ModelUsage(inputTokens: 1_000_000, outputTokens: 100_000))
      }
    } operation: { ContentPieceReaderModel(contentPieceID: id, markUpRuns: runs) }
    try await model.$content.load()
    await model.markUp()
    await runs.tasks[id]?.value
    await model.loadMarkUp()

    expectNoDifference(model.marks.map(\.name), ["Cast Iron Pan", "Grüner Veltliner"])
    expectNoDifference(model.marks.first?.linkURL, "https://shop.example/pan")
    expectNoDifference(model.marks.first?.decision, .undecided)
    let prompts = await calls.prompts
    let prompt = try #require(prompts.first)
    #expect(prompt.contains("Cast Iron Pan⟦1⟧"))
    #expect(!prompt.contains("shop.example"))
    #expect(!prompt.contains("alert(1)"))
    let tiers = await calls.tiers
    #expect(tiers == [.frontier(.anthropic)])
    // $2 in + $1 out for the stub's 1M / 100k tokens.
    expectNoDifference(model.markUpRun?.cost, 3.0)
    expectNoDifference(model.markUpNotice, "2 marked · 300¢")

    let kept = try #require(model.marks.first?.id)
    try await database.write { db in
      try ArticleMark.find(kept).update { $0.decision = #bind(MarkDecision.wanted) }.execute(db)
    }
    await model.markUp()
    await runs.tasks[id]?.value
    await model.loadMarkUp()
    expectNoDifference(model.marks.count, 2)
    expectNoDifference(model.marks.first(where: { $0.id == kept })?.decision, .wanted)
    expectNoDifference(model.markQuotes, [["Cast Iron Pan"], ["Grüner Veltliner"]])
  }

  @Test("Marking up again keeps the old marks when nothing comes back")
  func failedRerunKeepsMarks() async throws {
    let id = UUID(71_250)
    try await insertEmail(id, treatment: .newsletter)
    let fail = LockIsolated(false), runs = MarkUpRuns()
    let keys = APIKeyStore.testValue
    keys.setKey("k", for: .anthropic)
    let model = withDependencies {
      $0.apiKeyStore = keys
      $0.markUpModelClient = StubModelClient { _ in
        if fail.value { throw URLError(.notConnectedToInternet) }
        return ModelResponse(text: #"{"items":[{"quote":"Cast Iron Pan","kind":"product"}]}"#)
      }
    } operation: { ContentPieceReaderModel(contentPieceID: id, markUpRuns: runs) }
    try await model.$content.load()
    await model.markUp()
    await runs.tasks[id]?.value
    fail.setValue(true)
    await model.markUp()
    await runs.tasks[id]?.value
    await model.loadMarkUp()
    expectNoDifference(model.marks.map(\.name), ["Cast Iron Pan"])
    #expect(model.canFinishMarkUp)
  }

  @Test("A failed part says so and Finish runs only that part")
  func failedPartRetry() async throws {
    let id = UUID(71_300)
    let blocks = (0..<4).map { "<p>Section \($0) mentions Thing\($0). \(String(repeating: "filler ", count: 1_000))</p>" }
    try await insertEmail(id, treatment: .newsletter, html: blocks.joined())
    let calls = Calls(), runs = MarkUpRuns()
    let fail = LockIsolated(true)
    let keys = APIKeyStore.testValue
    keys.setKey("k", for: .anthropic)
    let model = withDependencies {
      $0.apiKeyStore = keys
      $0.markUpModelClient = StubModelClient { request in
        await calls.record(request)
        let text = request.messages.last?.text ?? ""
        if text.contains("Thing1."), fail.value { throw URLError(.timedOut) }
        let thing = (0..<4).first { text.contains("Thing\($0).") } ?? 0
        return ModelResponse(text: #"{"items":[{"quote":"Thing\#(thing)","kind":"other"}]}"#)
      }
    } operation: { ContentPieceReaderModel(contentPieceID: id, markUpRuns: runs) }
    try await model.$content.load()
    await model.markUp()
    await runs.tasks[id]?.value
    await model.loadMarkUp()
    #expect(model.markUpRun?.finishedParts == [0, 2, 3])
    #expect(model.markUpUnfinishedMessage?.hasPrefix("1 part wasn't marked.") == true)
    let before = await calls.count

    fail.setValue(false)
    // Another Reader, as after the app closed: the run is still owed a part, not stuck running.
    let reopened = withDependencies {
      $0.apiKeyStore = keys
      $0.markUpModelClient = model.markUpModelClient
    } operation: { ContentPieceReaderModel(contentPieceID: id, markUpRuns: MarkUpRuns()) }
    try await reopened.$content.load()
    await reopened.loadMarkUp()
    #expect(!reopened.isMarkingUp)
    #expect(reopened.canFinishMarkUp)
    await reopened.finishMarkUp()
    await reopened.markUpRuns.tasks[id]?.value
    await model.loadMarkUp()
    let after = await calls.count
    #expect(after == before + 1)
    #expect(model.markUpRun?.isFinished == true)
    #expect(model.markUpUnfinishedMessage == nil)
    expectNoDifference(model.marks.count, 4)
  }
}

@Suite(.serialized, .dependencies { try $0.bootstrapDatabase() })
struct MarkUpSyncTests {
  @Dependency(\.defaultDatabase) var database
  @Dependency(\.defaultSyncEngine) var engine

  @Test("Neither table syncs")
  func notSynced() async throws {
    let id = UUID(72_000)
    try await database.write { db in
      try ContentPiece.insert {
        ContentPiece.Draft(id: id, kind: .article, title: "P", publisher: "P", createdAt: .distantPast)
      }.execute(db)
      try ArticleMarkOperations.begin(pieceID: id, partsTotal: 1, wasCut: false, sourceKey: "s", model: "m", at: .distantPast, in: db)
      try ArticleMarkOperations.save(
        MarkUpPartResult(
          partIndex: 0,
          items: [MarkUpItem(name: "Thing", kind: .product, quotes: ["Thing"], position: 0)],
          dropped: 0, cost: 0.1, failure: nil),
        links: [], pieceID: id, in: db)
    }
    try await engine.start()
    try await engine.sendChanges()
    let types = try await database.read { db in try SyncMetadata.fetchAll(db).map(\.recordType) }
    #expect(!types.contains { $0.hasPrefix("articleMark") })
    engine.stop()
  }
}
