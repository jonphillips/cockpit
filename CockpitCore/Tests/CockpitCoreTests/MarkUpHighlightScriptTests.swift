#if os(macOS)
@testable import CockpitCore
import Foundation
import Testing
import WebKit

/// Runs the painter in a real macOS `WKWebView` with the page's own scripts off, as the Reader does.
@MainActor
struct MarkUpHighlightScriptTests {
  private final class Loader: NSObject, WKNavigationDelegate {
    var continuation: CheckedContinuation<Void, Never>?
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
      continuation?.resume()
      continuation = nil
    }
  }

  private let html = """
  <html><body><div id="a"><p>Try the <a href="https://x.example">Cast <b>Iron</b>
   Pan</a> today.</p><p>The pan is nice. Another pan.</p></div></body></html>
  """

  private func load(_ html: String) async -> (WKWebView, Loader) {
    let configuration = WKWebViewConfiguration()
    configuration.defaultWebpagePreferences.allowsContentJavaScript = false
    let view = WKWebView(frame: .init(x: 0, y: 0, width: 400, height: 400), configuration: configuration)
    let loader = Loader()
    view.navigationDelegate = loader
    await withCheckedContinuation { continuation in
      loader.continuation = continuation
      view.loadHTMLString(html, baseURL: nil)
    }
    return (view, loader)
  }

  private func run(_ source: String, _ marks: [[String]], in view: WKWebView) async throws -> Int {
    let result = try await view.callAsyncJavaScript(
      source, arguments: ["marks": marks], in: nil, contentWorld: .defaultClient)
    return (result as? Int) ?? -99
  }

  private func painted(in view: WKWebView) async throws -> [String] {
    // The highlight lives in the client world, so read it from there.
    let result = try await view.callAsyncJavaScript(
      "const h = CSS.highlights.get('cockpit-markup'); return h ? [...h].map(r => r.toString().replace(/\\s+/g, ' ')) : [];",
      arguments: [:], in: nil, contentWorld: .defaultClient)
    return result as? [String] ?? []
  }

  /// The text node each painted range starts in.
  private func starts(in view: WKWebView) async throws -> [String] {
    let result = try await view.callAsyncJavaScript(
      "const h = CSS.highlights.get('cockpit-markup'); return h ? [...h].map(r => r.startContainer.data) : [];",
      arguments: [:], in: nil, contentWorld: .defaultClient)
    return result as? [String] ?? []
  }

  private func outerHTML(_ view: WKWebView) async throws -> String {
    let result = try await view.callAsyncJavaScript(
      "return document.documentElement.outerHTML;", arguments: [:], in: nil, contentWorld: .defaultClient)
    return result as? String ?? ""
  }

  @Test("A quote across elements is found, a repeated word marks the right place, and the HTML is unchanged")
  func paints() async throws {
    let (view, loader) = await load(html)
    _ = loader
    let before = try await outerHTML(view)
    let found = try await run(MarkUpHighlightScript.paint, [["Cast Iron Pan", "pan"], ["pan"]], in: view)
    #expect(found == 3)
    let ranges = try await painted(in: view)
    #expect(ranges == ["Cast Iron Pan", "pan", "pan"])
    // Each search starts where the last ended: the "pan" quotes land in the second paragraph, not the link.
    let starts = try await starts(in: view)
    #expect(starts.dropFirst().allSatisfy { $0.hasPrefix("The pan is nice") })
    let after = try await outerHTML(view)
    #expect(before == after)
  }

  @Test("A quote that isn't on the page is skipped, and running twice doesn't double anything")
  func idempotent() async throws {
    let (view, loader) = await load(html)
    _ = loader
    _ = try await run(MarkUpHighlightScript.paint, [["Cast Iron Pan"]], in: view)
    let found = try await run(MarkUpHighlightScript.paint, [["Cast Iron Pan"], ["Not here"]], in: view)
    #expect(found == 1)
    #expect(try await painted(in: view) == ["Cast Iron Pan"])
    let sheets = try await view.callAsyncJavaScript(
      "return document.adoptedStyleSheets.length;", arguments: [:], in: nil, contentWorld: .defaultClient)
    #expect((sheets as? Int) == 1)
    _ = try await run(MarkUpHighlightScript.clear, [], in: view)
    #expect(try await painted(in: view).isEmpty)
  }

  @Test("Hidden preview text and parts of words are never marked, and capitals are matched first")
  func visibleWholeWords() async throws {
    let (view, loader) = await load("""
    <html><body><div style="display:none">Heart Roasters inside</div>
    <div style="font-size:1px">Heart Roasters inside</div><p>Our company has heart.</p>
    <p>We drink <b>Heart</b> and own a pan.</p></body></html>
    """)
    _ = loader
    #expect(try await run(MarkUpHighlightScript.paint, [["Heart"], ["pan"], ["Roasters"]], in: view) == 2)
    #expect(try await painted(in: view) == ["Heart", "pan"])
    #expect(try await starts(in: view) == ["Heart", " and own a pan."])
  }

  @Test("Words on either side of a block or line break are still whole words, and a drop cap stays in its word")
  func minified() async throws {
    let (view, loader) = await load(
      "<html><body><p>Radio Bakery</p><p>is near Welcome Home<br>and <b>Metro</b>graph.</p>"
        + "<table><tr><td>Noble Street</td><td>Coffee</td></tr></table>"
        + "<p><span style='float:left'>C</span>ast iron</p></body></html>")
    _ = loader
    let marks = [["Radio Bakery"], ["Welcome Home"], ["Metrograph"], ["Noble Street"], ["Coffee"], ["Cast iron"]]
    #expect(try await run(MarkUpHighlightScript.paint, marks, in: view) == 6)
  }

  @Test("A name lights up each time it's said, without claiming a longer name or a plain word")
  func repeats() async throws {
    let (view, loader) = await load("""
    <html><body><p>The New Yorker, New York and a pan.</p>
    <p>I read the New Yorker and the New York Post.</p><p>New York has a pan for the wsj, not the WSJ.</p><p>The new yorker, in Heart, with heart.</p></body></html>
    """)
    _ = loader
    let marks = [["The New Yorker"], ["New York"], ["pan"], ["New York Post"], ["wsj"], ["Heart"]]
    #expect(try await run(MarkUpHighlightScript.paint, marks, in: view) == 6)
    let ranges = try await painted(in: view).sorted()
    #expect(ranges == [
      "Heart", "New York", "New York", "New York Post", "New Yorker", "The New Yorker", "new yorker", "pan", "wsj",
    ])
  }

  @Test("A hidden mark still holds its place, so the next one doesn't move")
  func hiddenKeepsPlace() async throws {
    let (view, loader) = await load("<html><body><p>pan one</p><p>skip this</p><p>pan two</p></body></html>")
    _ = loader
    let found = try await view.callAsyncJavaScript(
      MarkUpHighlightScript.paint, arguments: ["marks": [["skip"], ["pan"]], "decisions": ["hidden", "undecided"]],
      in: nil, contentWorld: .defaultClient)
    #expect((found as? Int) == 1)
    #expect(try await starts(in: view) == ["pan two"])
  }

  @Test("Each decision paints its own highlight, and a tap finds the mark under it")
  func decisionsAndHits() async throws {
    let (view, loader) = await load(html)
    _ = loader
    let found = try await view.callAsyncJavaScript(
      MarkUpHighlightScript.paint,
      arguments: ["marks": [["Cast Iron Pan"], ["pan"]], "decisions": ["wanted", "skipped"]],
      in: nil, contentWorld: .defaultClient)
    #expect((found as? Int) == 2)
    let names = try await view.callAsyncJavaScript(
      "return ['cockpit-markup', 'cockpit-markup-wanted', 'cockpit-markup-skipped'].map(n => CSS.highlights.has(n));",
      arguments: [:], in: nil, contentWorld: .defaultClient)
    #expect((names as? [Bool]) == [false, true, true])
    // The rectangle of the second mark, read back from the page, is where a tap lands on it.
    let rect = try await view.callAsyncJavaScript(
      "const r = [...CSS.highlights.get('cockpit-markup-skipped')][0].getBoundingClientRect(); return [r.left + 2, r.top + 2];",
      arguments: [:], in: nil, contentWorld: .defaultClient) as? [Double] ?? []
    let width = Double(view.frame.width)
    let hit = try await view.callAsyncJavaScript(
      MarkUpHighlightScript.hit, arguments: ["x": rect[0], "y": rect[1], "width": width],
      in: nil, contentWorld: .defaultClient) as? [String: Any]
    #expect((hit?["mark"] as? Int) == 1)
    let miss = try await view.callAsyncJavaScript(
      MarkUpHighlightScript.hit, arguments: ["x": 399.0, "y": 399.0, "width": width],
      in: nil, contentWorld: .defaultClient)
    #expect(miss is NSNull || miss == nil)
    let located = try await view.callAsyncJavaScript(
      MarkUpHighlightScript.locate, arguments: ["index": 1, "width": width],
      in: nil, contentWorld: .defaultClient) as? [String: Any]
    #expect(located?["y"] != nil)
    _ = try await run(MarkUpHighlightScript.clear, [], in: view)
    let after = try await view.callAsyncJavaScript(
      MarkUpHighlightScript.hit, arguments: ["x": rect[0], "y": rect[1], "width": width],
      in: nil, contentWorld: .defaultClient)
    #expect(after is NSNull || after == nil)
  }
}
#endif
