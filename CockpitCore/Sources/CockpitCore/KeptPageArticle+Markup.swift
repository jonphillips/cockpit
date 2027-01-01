import Foundation
import SwiftSoup

extension KeptPageArticle {
  static let stylesheet = """
    :root { color-scheme: light dark; }
    html { -webkit-text-size-adjust: 100%; }
    body { margin: 0 auto; max-width: 42rem; padding: 0; background: transparent; color: CanvasText; \
    font: 19px/1.6 -apple-system, system-ui, sans-serif; overflow-wrap: break-word; }
    h1, h2, h3, h4, h5, h6 { line-height: 1.25; margin: 1.6em 0 0.5em; }
    h1 { font-size: 1.6em; } h2 { font-size: 1.4em; } h3 { font-size: 1.2em; } h4, h5, h6 { font-size: 1em; }
    p, ul, ol, dl, pre, table, figure, blockquote { margin: 0 0 1em; }
    a { color: LinkText; }
    img { max-width: 100%; height: auto; border-radius: 6px; }
    figure { margin-left: 0; margin-right: 0; }
    figcaption, caption { font-size: 0.8em; opacity: 0.7; margin-top: 0.4em; }
    blockquote { margin-left: 0; padding-left: 1em; border-left: 3px solid GrayText; }
    pre { overflow-x: auto; padding: 0.75em; font-size: 0.85em; border-radius: 6px; background: rgba(128,128,128,0.15); }
    code { font-family: ui-monospace, Menlo, monospace; font-size: 0.9em; }
    table { border-collapse: collapse; display: block; overflow-x: auto; font-size: 0.9em; }
    th, td { border: 1px solid GrayText; padding: 0.3em 0.6em; text-align: left; }
    hr { border: 0; border-top: 1px solid GrayText; opacity: 0.4; margin: 2em 0; }
    """

  // MARK: Serializing

  static let keptTags: Set<String> = [
    "h1", "h2", "h3", "h4", "h5", "h6", "p", "br", "hr", "em", "i", "strong", "b", "u", "s", "del", "ins",
    "sub", "sup", "mark", "small", "code", "pre", "kbd", "abbr", "cite", "q", "blockquote", "ul", "ol", "li",
    "dl", "dt", "dd", "figure", "figcaption", "table", "thead", "tbody", "tfoot", "tr", "th", "td", "caption",
    "div",
  ]
  static let voidTags: Set<String> = ["br", "hr"]
  static let blockTags: Set<String> = [
    "p", "div", "li", "blockquote", "figure", "figcaption", "ul", "ol", "h1", "h2", "h3", "h4", "h5", "h6",
    "table", "tr", "dl",
  ]

  static func serialize(_ node: Node, address: URL?) -> String {
    if let text = node as? TextNode { return escape(text.getWholeText()) }
    guard let element = node as? Element else { return "" }
    let tag = element.tagName().lowercased()
    let inner = { element.getChildNodes().map { serialize($0, address: address) }.joined() }

    switch tag {
    case "img": return image(element, address: address)
    case "picture": return inner()
    case "a":
      let content = inner()
      guard !content.isEmpty, let href = resolved(try? element.attr("href"), against: address) else { return content }
      return "<a href=\"\(escape(href))\">\(content)</a>"
    case "th", "td":
      let content = inner()
      var attributes = ""
      for name in ["colspan", "rowspan"] {
        if let value = try? element.attr(name), Int(value) != nil { attributes += " \(name)=\"\(value)\"" }
      }
      return "<\(tag)\(attributes)>\(content)</\(tag)>"
    default:
      guard keptTags.contains(tag) else { return inner() }
      if voidTags.contains(tag) { return "<\(tag)>" }
      let content = inner()
      if blockTags.contains(tag), isBlank(content) { return "" }
      return "<\(tag)>\(content)</\(tag)>"
    }
  }

  /// A block with no text and no picture, left behind when its button or widget was removed.
  static func isBlank(_ markup: String) -> Bool {
    if markup.contains("<img") { return false }
    return (HTMLText.normalizedText(from: markup) ?? "").isEmpty
  }

  static func image(_ element: Element, address: URL?) -> String {
    if EmailImageSignals.isTrackingPixel(element) { return "" }
    // A lazy-loaded image keeps its real address in a data attribute and a placeholder in `src`.
    var candidates: [String?] = []
    for name in ["data-src", "data-original", "data-lazy-src"] { candidates.append(try? element.attr(name)) }
    candidates.append(try? element.attr("src"))
    candidates.append(largestSource(in: (try? element.attr("data-srcset")) ?? ""))
    candidates.append(largestSource(in: (try? element.attr("srcset")) ?? ""))
    guard let source = candidates.lazy.compactMap({ resolved($0, against: address) }).first else {
      return ""
    }
    let alt = (try? element.attr("alt")) ?? ""
    return "<img src=\"\(escape(source))\" alt=\"\(escape(alt))\">"
  }

  static func largestSource(in srcset: String) -> String? {
    let parsed = srcset.split(separator: ",").compactMap { candidate -> (String, Double)? in
      let parts = candidate.split(whereSeparator: \.isWhitespace)
      guard let url = parts.first else { return nil }
      let weight = parts.dropFirst().first.flatMap { Double($0.dropLast()) } ?? 1
      return (String(url), weight)
    }
    return parsed.max { $0.1 < $1.1 }?.0
  }

  static func resolved(_ value: String?, against address: URL?) -> String? {
    guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty,
      !value.hasPrefix("#"), let url = URL(string: value, relativeTo: address)?.absoluteURL,
      let scheme = url.scheme?.lowercased()
    else { return nil }
    return scheme == "http" || scheme == "https" ? url.absoluteString : nil
  }

  static func escape(_ text: String) -> String {
    text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
  }
}
