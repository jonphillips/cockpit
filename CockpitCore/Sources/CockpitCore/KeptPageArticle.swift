import Foundation
import SwiftSoup

/// The article inside a kept web page: its markup, kept for reading, with the site's furniture left out.
/// This is not the shared plain-text filter other apps use for a parser or a model; here the headings,
/// links, lists, quotes, images, tables and code survive (DECISIONS §49).
public enum KeptPageArticle {
  public struct Extraction: Equatable, Sendable {
    /// Clean markup: no classes, styles, scripts or handlers, with absolute links and image addresses.
    public let html: String
    /// The same article as readable text, by the normalizer every other body uses.
    public let text: String
    public var wordCount: Int { text.split(whereSeparator: \.isWhitespace).count }
  }

  /// Below this many words no root is an article, and the Reader falls back to the held text.
  public static let wordMinimum = 100

  /// Nil when the page has no root holding `wordMinimum` words, or cannot be parsed.
  public static func extract(html: String, address: URL?, title: String) -> Extraction? {
    guard let document = try? SwiftSoup.parse(html, address?.absoluteString ?? "") else { return nil }
    let address = baseAddress(of: document, address: address)
    removePageFurniture(from: document)
    for root in candidateRoots(in: document) {
      if let extraction = clean(root, address: address, title: title), extraction.wordCount >= wordMinimum {
        return extraction
      }
    }
    return nil
  }

  /// A complete document for the Reader's HTML path: the article under Cockpit's own small stylesheet.
  static func readerDocument(_ extraction: Extraction) -> String {
    """
      <!DOCTYPE html><html><head><meta charset="utf-8">\
      <meta name="color-scheme" content="light dark">\
      <style>\(stylesheet)</style></head><body><article>\(extraction.html)</article></body></html>
      """
  }

  /// What relative addresses resolve against: the page's `base`, or its own canonical address when that is the
  /// stored one with the trailing slash the stored one drops.
  private static func baseAddress(of document: Document, address: URL?) -> URL? {
    if let base = (try? document.select("base[href]").first()?.attr("href")).flatMap({ resolved($0, against: address) }) {
      return URL(string: base)
    }
    guard let address,
      let canonical = (try? document.select("link[rel=canonical]").first()?.attr("href"))
        .flatMap({ resolved($0, against: address) }).flatMap(URL.init(string:)),
      ContentIdentity.normalizedURLString(canonical) == ContentIdentity.normalizedURLString(address)
    else { return address }
    return canonical
  }

  // MARK: Choosing the root

  private static let alwaysRemoved: Set<String> = [
    "script", "style", "noscript", "template", "form", "button", "nav", "aside", "footer", "iframe", "svg",
    "input", "select", "textarea", "dialog", "object", "embed", "canvas", "audio", "video",
  ]

  private static func removePageFurniture(from document: Document) {
    let all = (try? document.select("*").array()) ?? []
    for element in all where element.parent() != nil {
      let tag = element.tagName().lowercased()
      if tag == "html" || tag == "body" { continue }
      if alwaysRemoved.contains(tag) || isHidden(element) || isFurnitureBlock(element) {
        _ = try? element.remove()
      }
    }
  }

  private static func isHidden(_ element: Element) -> Bool {
    if element.hasAttr("hidden") { return true }
    if ((try? element.attr("aria-hidden")) ?? "").lowercased() == "true" { return true }
    let style = ((try? element.attr("style")) ?? "").lowercased().filter { !$0.isWhitespace }
    return style.contains("display:none") || style.contains("visibility:hidden")
  }

  private static let furnitureName = try? NSRegularExpression(
    pattern: #"(?:^|[\s_-])(?:share|sharing|social|subscribe|subscription|newsletter|signup|paywall|gift|comments?|related|promo|sidebar|popup|modal|cookie|advert|button|btn)(?:$|[\s_-])"#)

  /// A share or subscribe block, by its class or id. A wrapper that holds a run of real paragraphs is left
  /// alone, because some sites name the whole body after the widgets inside it.
  private static func isFurnitureBlock(_ element: Element) -> Bool {
    let name = (((try? element.className()) ?? "") + " " + element.id()).lowercased()
    let role = ((try? element.attr("role")) ?? "").lowercased()
    let matches = role == "button"
      || furnitureName?.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
    return matches && paragraphWords(of: element) < 60 && !holdsRoot(element)
  }

  /// An article can be named for its site's furniture ("newsletter-post") and hold its text in lists.
  private static func holdsRoot(_ element: Element) -> Bool {
    (try? element.select("article, main, [role=main]").isEmpty()) == false
  }

  private static func paragraphWords(of element: Element) -> Int {
    ((try? element.select("p").array()) ?? []).reduce(0) { $0 + words(in: (try? $1.text()) ?? "") }
  }

  private static func words(in text: String) -> Int {
    text.split(whereSeparator: \.isWhitespace).count
  }

  /// The article with the most paragraph text, else `main`, else the element whose own paragraphs hold the most.
  private static func candidateRoots(in document: Document) -> [Element] {
    var roots: [Element] = []
    let articles = ((try? document.select("article").array()) ?? [])
      .sorted { paragraphWords(of: $0) > paragraphWords(of: $1) }
    if let article = articles.first { roots.append(article) }
    if let main = try? document.select("main, [role=main]").first() { roots.append(main) }
    let byOwnParagraphs = ((try? document.select("body, body *").array()) ?? [])
      .map { element in
        (element, element.children().array().filter { $0.tagName().lowercased() == "p" }
          .reduce(0) { $0 + words(in: (try? $1.text()) ?? "") })
      }
      .filter { $0.1 > 0 }
      .max { $0.1 < $1.1 }
    if let best = byOwnParagraphs?.0 { roots.append(best) }
    // The same element twice would be cleaned twice for the same answer.
    return roots.enumerated().filter { index, root in !roots[..<index].contains { $0 === root } }.map(\.element)
  }

  // MARK: Cleaning

  private static func clean(_ root: Element, address: URL?, title: String) -> Extraction? {
    removeLinkDenseLists(in: root)
    removeRepeatedTitle(in: root, title: title)
    let html = root.getChildNodes().map { serialize($0, address: address) }.joined()
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !html.isEmpty, let text = HTMLText.normalizedText(from: html) else { return nil }
    return Extraction(html: html, text: text)
  }

  private static func removeLinkDenseLists(in root: Element) {
    for list in (try? root.select("ul, ol").array()) ?? [] where list.parent() != nil {
      let items = (try? list.select("> li").array()) ?? []
      guard items.count >= 3 else { continue }
      let total = words(in: (try? list.text()) ?? "")
      let linked = ((try? list.select("a").array()) ?? []).reduce(0) { $0 + words(in: (try? $1.text()) ?? "") }
      if total > 0, Double(linked) / Double(total) > 0.7 { _ = try? list.remove() }
    }
  }

  /// The Reader's header already shows the title, so a leading heading that repeats it goes.
  private static func removeRepeatedTitle(in root: Element, title: String) {
    let wanted = comparable(title)
    guard !wanted.isEmpty else { return }
    guard let element = try? root.select("h1, h2, h3, h4, h5, h6").first() else { return }
    let heading = comparable((try? element.text()) ?? "")
    if !heading.isEmpty, heading == wanted || (heading.count >= 12 && wanted.contains(heading)) {
      _ = try? element.remove()
    }
  }

  private static func comparable(_ text: String) -> String {
    text.lowercased().filter { $0.isLetter || $0.isNumber }
  }
}
