@testable import CockpitCore
import Dependencies
import DependenciesTestSupport
import Foundation
import SQLiteData
import Testing

private let address = URL(string: "https://www.example.com/posts/invented-soap")!
private let title = "Twelve ways to make invented soap"

/// `count` words of invented prose, so a fixture clears the hundred-word floor.
private func prose(_ count: Int, _ seed: String = "lather") -> String {
  (0..<count).map { "\(seed)\($0 % 7)" }.joined(separator: " ") + "."
}

/// A Substack-shaped page: title, byline, counts and Share around a body with links, a list and an image.
private let substackPage = """
  <html><head><title>\(title) | Example</title><script>track()</script><style>p{color:red}</style></head><body>
  <nav><a href="/">Home</a><a href="/archive">Archive</a></nav>
  <article class="post" onclick="x()">
    <div class="post-header"><h1 class="title">Twelve ways to make invented soap</h1>
      <h3 class="subtitle">A gentle start</h3><div class="byline">By A. Writer</div>
      <div class="post-ufi"><button>12 likes</button><button>3 comments</button>
        <a class="button primary" href="/share">Share</a><a class="gift" href="/gift">Give gift</a></div></div>
    <div class="body markup" style="color:blue">
      <p>First, <em>warm</em> the oil and read <a href="/guide">the guide</a> and <a href="https://other.example/x">this</a>. \(prose(60))</p>
      <h2 class="section">Steps</h2>
      <ul><li>Measure the lye</li><li>Pour slowly</li><li>Stir with patience</li></ul>
      <figure><img src="/img/bar.jpg" alt="A bar" class="wide"><figcaption>The finished bar</figcaption></figure>
      <blockquote>Soap is patience.</blockquote>
      <p>\(prose(60, "rinse"))</p>
      <div class="subscribe-widget"><p>Subscribe to keep reading.</p><a class="button" href="/subscribe">Subscribe now</a></div>
      <p><img src="https://track.example/1x1.gif" width="1" height="1"></p>
    </div>
    <div class="post-footer"><a class="button" href="/share">Share</a></div>
  </article>
  <footer>Legal</footer></body></html>
  """

@Suite(.serialized, .dependencies {
  $0.uuid = .incrementing
  $0.date.now = Date(timeIntervalSince1970: 1_000_000)
  try $0.bootstrapDatabase()
})
struct KeptPageArticleTests {
  @Dependency(\.defaultDatabase) private var database

  @Test func aSubstackPageKeepsItsBodyAndDropsItsFurniture() throws {
    let article = try #require(KeptPageArticle.extract(html: substackPage, address: address, title: title))
    let html = article.html
    // Kept, with links made absolute and the site's classes and styles gone.
    #expect(html.contains("<em>warm</em>"))
    #expect(html.contains("<a href=\"https://www.example.com/guide\">the guide</a>"))
    #expect(html.contains("<a href=\"https://other.example/x\">this</a>"))
    #expect(html.contains("<h2>Steps</h2>"))
    #expect(html.contains("<li>Pour slowly</li>"))
    #expect(html.contains("<img src=\"https://www.example.com/img/bar.jpg\" alt=\"A bar\">"))
    #expect(html.contains("<figcaption>The finished bar</figcaption>"))
    #expect(html.contains("<blockquote>Soap is patience.</blockquote>"))
    #expect(html.contains("A gentle start"))
    #expect(!html.contains("class="))
    #expect(!html.contains("style="))
    #expect(!html.contains("onclick"))
    // Dropped: the repeated title, counts, Share, the subscribe block, the tracker, script and nav.
    #expect(!html.contains("<h1"))
    #expect(!article.text.contains("likes"))
    #expect(!article.text.contains("Share"))
    #expect(!article.text.contains("Give gift"))
    #expect(!article.text.contains("Subscribe"))
    #expect(!html.contains("track.example"))
    #expect(!article.text.contains("track()"))
    #expect(!article.text.contains("Archive"))
    #expect(!article.text.contains("Legal"))
  }

  @Test func aPageWithNoArticleUsesTheElementWithTheMostParagraphText() throws {
    let page = """
      <html><body><div id="menu"><p>Short menu blurb.</p></div>
      <div id="story"><p>\(prose(70))</p><p>\(prose(70, "foam"))</p></div>
      <div id="rail"><p>\(prose(20, "ad"))</p></div></body></html>
      """
    let article = try #require(KeptPageArticle.extract(html: page, address: address, title: title))
    #expect(article.text.contains("foam3"))
    #expect(!article.text.contains("menu blurb"))
    #expect(!article.text.contains("ad3"))
  }

  @Test func mainBeatsTheLooseElementWhenThereIsNoArticle() throws {
    let page = """
      <html><body><div><p>\(prose(300, "loose"))</p></div>
      <main><p>\(prose(120, "main"))</p></main></body></html>
      """
    let article = try #require(KeptPageArticle.extract(html: page, address: address, title: title))
    #expect(article.text.contains("main3"))
    #expect(!article.text.contains("loose3"))
  }

  @Test func aLazyImageUsesItsRealAddressAndRelativeLinksResolve() throws {
    let page = """
      <html><body><article><p>\(prose(120)) <a href="../other">relative</a> <a href="#notes">jump</a>
      <a href="javascript:alert(1)">bad</a></p>
      <img src="data:image/gif;base64,R0lGOD" data-src="/lazy/real.jpg" alt="Lazy">
      <img src="" srcset="/small.jpg 400w, /big.jpg 1200w" alt="Sized"></article></body></html>
      """
    let html = try #require(KeptPageArticle.extract(html: page, address: address, title: title)).html
    #expect(html.contains("<img src=\"https://www.example.com/lazy/real.jpg\" alt=\"Lazy\">"))
    #expect(html.contains("<img src=\"https://www.example.com/big.jpg\" alt=\"Sized\">"))
    #expect(html.contains("<a href=\"https://www.example.com/other\">relative</a>"))
    #expect(html.contains("<a href=\"https://www.example.com/posts/invented-soap#notes\">jump</a>"))
    #expect(!html.contains("javascript"))
  }

  @Test func linkDenseListsGoAndOnlyTheLeadingRepeatedTitleGoes() throws {
    let page = """
      <html><body><article><h2>\(title)</h2><p>\(prose(120))</p><h2>\(title)</h2>
      <ul><li><a href="/a">One link</a></li><li><a href="/b">Two link</a></li><li><a href="/c">Three link</a></li></ul>
      </article></body></html>
      """
    let html = try #require(KeptPageArticle.extract(html: page, address: address, title: title)).html
    #expect(html.components(separatedBy: "<h2>").count == 2)
    #expect(!html.contains("One link"))
  }

  @Test func aPageWithTooLittleTextHasNoArticle() {
    let page = "<html><body><article><p>\(prose(40))</p></article></body></html>"
    #expect(KeptPageArticle.extract(html: page, address: address, title: title) == nil)
  }

  @Test func theReaderDocumentCarriesCockpitsOwnStyleAndNoScript() throws {
    let document = KeptPageArticle.readerDocument(
      try #require(KeptPageArticle.extract(html: substackPage, address: address, title: title)))
    #expect(EmailPresentation.kind(html: document) == .letter)
    #expect(document.contains("color-scheme"))
    #expect(document.contains("<article>"))
    #expect(!document.contains("<script"))
    #expect(!document.contains("track()"))
  }

  // MARK: What the Reader gets

  @Test @MainActor func aKeptPageReadsAsItsArticleInTheReader() async throws {
    let model = try await reader(keep(substackPage))
    #expect(model.bodyPresentation == .preparing)
    await model.prepareKeptPage()
    guard case let .html(rawHTML) = model.bodyPresentation else {
      Issue.record("expected the article as HTML")
      return
    }
    #expect(rawHTML.contains("the guide"))
    #expect(!rawHTML.contains("Subscribe now"))
    // The readable text is the article's too.
    let text = try #require(model.row?.localNormalizedText)
    #expect(text.contains("Pour slowly"))
    #expect(!text.contains("12 likes"))
  }

  @Test @MainActor func aKeptPageWithNoCaptureOnThisDeviceFallsBackToItsText() async throws {
    let pieceID = try await keep(substackPage)
    try await database.write { db in try Artifact.delete().execute(db) }
    let model = try await reader(pieceID)
    guard case .inline = model.bodyPresentation else {
      Issue.record("expected today's text")
      return
    }
  }

  @Test @MainActor func aCaptureWithNoRootHoldingAHundredWordsFallsBackToItsText() async throws {
    let model = try await reader(keep("<html><body><article><p>\(prose(40))</p></article></body></html>"))
    await model.prepareKeptPage()
    guard case .inline = model.bodyPresentation else {
      Issue.record("expected today's text")
      return
    }
  }

  @Test @MainActor func aPreviewDoesNotHideFullerTextFromAStream() async throws {
    let pieceID = try await keep("<html><body><article><p>\(prose(110))</p></article></body></html>")
    try await database.write { db in
      try NormalizedTextOperations.store(prose(400, "whole"), for: pieceID, in: db)
    }
    let model = try await reader(pieceID)
    await model.prepareKeptPage()
    guard case let .inline(text, _) = model.bodyPresentation else {
      Issue.record("expected the fuller text")
      return
    }
    #expect(text.contains("whole3"))
  }

  @Test func aShortPreviewAndItsSidebarNeitherBlockNorReplaceTheArticle() async throws {
    let preview = """
      <html><body><article><p>\(prose(40))</p></article>
      <div class="rail"><div>\(prose(600, "furniture"))</div></div></body></html>
      """
    let full = "<html><body><article><p>\(prose(110))</p><p>\(prose(150, "later"))</p></article></body></html>"
    let pieceID = try await keep(preview)
    _ = try await keep(full)
    try await database.read { db in
      try #expect(NormalizedTextOperations.text(for: pieceID, in: db)?.contains("later3") == true)
    }
    // Signed out again.
    _ = try await keep(preview)
    try await database.read { db in
      try #expect(NormalizedTextOperations.text(for: pieceID, in: db)?.contains("later3") == true)
      try #expect(Artifact.all.fetchOne(db)?.rawSourceText == full)
    }
  }

  @Test func relativeAddressesUseThePagesOwnCanonicalAddress() throws {
    let page = """
      <html><head><link rel="canonical" href="https://www.example.com/posts/invented-soap/"></head><body>
      <article class="newsletter-post"><ul><li>\(prose(120))</li></ul><img src="cover.jpg" alt=""></article></body></html>
      """
    let html = try #require(KeptPageArticle.extract(html: page, address: address, title: title)).html
    #expect(html.contains("https://www.example.com/posts/invented-soap/cover.jpg"))
  }

  @Test func anImageAddressMayHoldCommas() {
    let srcset = "https://cdn.example/w_424,c_limit/a.jpg 424w, https://cdn.example/w_1456,c_limit/a.jpg 1456w"
    #expect(KeptPageArticle.largestSource(in: srcset) == "https://cdn.example/w_1456,c_limit/a.jpg")
  }

  @Test func aPreviewKeptAgainAfterSigningInUpdates() async throws {
    let preview = """
      <html><body><article><p>\(prose(110))</p><p>Subscribe to read the rest.</p></article>
      <aside><p>\(prose(400, "furniture"))</p></aside></body></html>
      """
    let full = "<html><body><article><p>\(prose(110))</p><p>\(prose(150, "later"))</p></article></body></html>"
    let pieceID = try await keep(preview)
    try await database.read { db in
      try #expect(NormalizedTextOperations.text(for: pieceID, in: db)?.contains("later") == false)
    }
    _ = try await keep(full)
    try await database.read { db in
      try #expect(NormalizedTextOperations.text(for: pieceID, in: db)?.contains("later3") == true)
      try #expect(Artifact.all.fetchOne(db)?.rawSourceText == full)
    }
  }

  @Test func furnitureAloneCannotBlockABetterCopy() async throws {
    // The held text was taken from the whole page, so it is longer than the article inside it.
    let furnished = """
      <html><body><article><p>\(prose(110))</p></article><div class="rest"><p>\(prose(300, "chrome"))</p></div></body></html>
      """
    let better = "<html><body><article><p>\(prose(110))</p><p>\(prose(60, "extra"))</p></article></body></html>"
    let pieceID = try await keep(furnished)
    try await database.write { db in
      try NormalizedTextOperations.store(HTMLText.normalizedText(from: furnished) ?? "", for: pieceID, in: db)
    }
    _ = try await keep(better)
    try await database.read { db in
      try #expect(NormalizedTextOperations.text(for: pieceID, in: db)?.contains("extra3") == true)
    }
  }

  private func keep(_ html: String) async throws -> ContentPiece.ID {
    try await database.write { db in
      try KeptPageOperations.keep(
        url: address, title: title, html: html, artifactID: UUID(), at: Date(timeIntervalSince1970: 1_000_000), in: db)
    }
  }

  @MainActor private func reader(_ id: ContentPiece.ID) async throws -> ContentPieceReaderModel {
    let model = ContentPieceReaderModel(contentPieceID: id)
    try await model.$content.load()
    return model
  }
}
