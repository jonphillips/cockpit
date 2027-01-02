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
}
#endif
