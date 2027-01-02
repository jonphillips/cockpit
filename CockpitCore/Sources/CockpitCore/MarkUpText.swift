import Foundation

/// The article's text as Mark Up sends it (DECISIONS §50): block text in order, whitespace collapsed,
/// each link's text followed by `⟦n⟧`. The addresses stay on this device; only the numbers go.
public struct MarkUpArticle: Equatable, Sendable {
  public struct Block: Equatable, Sendable {
    public var text: String
    public var isHeading: Bool
  }

  public var blocks: [Block]
  /// Link `n` is `links[n - 1]`. One address is one number.
  public var links: [String]

  public init(blocks: [Block], links: [String]) {
    self.blocks = blocks
    self.links = links
  }

  /// Over this many characters, Mark Up marks the opening and says so.
  public static let characterLimit = 120_000
  public static let partSize = 6_000

  public var characterCount: Int { blocks.reduce(0) { $0 + $1.text.count } }
  public var isEmpty: Bool { blocks.isEmpty }
  /// Names this text, so parts left over from one run are never filled in from another.
  public var key: String {
    ContentIdentity.uuidV5(
      namespace: ContentIdentity.cockpitNamespace, name: blocks.map(\.text).joined(separator: "\n")).uuidString
  }

  public init(html: String) {
    var parser = MarkUpHTMLParser()
    parser.parse(html)
    self.init(blocks: parser.blocks, links: parser.links)
  }

  /// Splits at block boundaries into parts of about `partSize` characters. Each carries the last
  /// heading before it. Returns the parts and whether the article was cut at `characterLimit`.
  public func parts(
    partSize: Int = MarkUpArticle.partSize, limit: Int = MarkUpArticle.characterLimit
  ) -> (parts: [MarkUpPart], wasCut: Bool) {
    var parts: [MarkUpPart] = []
    var current: [String] = []
    var currentSize = 0
    var heading: String?
    var partHeading: String?
    var total = 0
    var wasCut = false

    func flush() {
      guard !current.isEmpty else { return }
      parts.append(MarkUpPart(index: parts.count, heading: partHeading, text: current.joined(separator: "\n")))
      current = []
      currentSize = 0
    }

    for block in blocks {
      if total >= limit { wasCut = true; break }
      var text = block.text
      if total + text.count > limit { text = String(text.prefix(limit - total)); wasCut = true }
      if currentSize > 0, currentSize + text.count > partSize { flush() }
      if current.isEmpty { partHeading = heading }
      current.append(text)
      currentSize += text.count
      total += text.count
      if block.isHeading { heading = Self.withoutMarkers(block.text) }
      if wasCut { break }
    }
    flush()
    return (parts, wasCut)
  }

  /// `⟦n⟧` markers removed, whitespace collapsed: what a quote is checked against.
  static func withoutMarkers(_ text: String) -> String {
    collapsed(text.replacingOccurrences(of: "⟦\\d+⟧", with: "", options: .regularExpression))
  }

  static func collapsed(_ text: String) -> String {
    text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }
}

public struct MarkUpPart: Equatable, Sendable, Identifiable {
  public var index: Int
  public var heading: String?
  public var text: String
  public var id: Int { index }
}

/// A small tag scanner, enough for mail and kept pages. It never builds a tree: it only needs block
/// boundaries, headings and anchors.
struct MarkUpHTMLParser {
  private(set) var blocks: [MarkUpArticle.Block] = []
  private(set) var links: [String] = []
  private var current = ""
  private var currentIsHeading = false
  private var openLink: Int?
  private var openLinkText = ""

  private static let blockTags: Set<String> = [
    "p", "div", "li", "ul", "ol", "tr", "table", "blockquote", "section", "article", "header", "footer",
    "h1", "h2", "h3", "h4", "h5", "h6", "br", "hr", "figure", "figcaption", "td", "th", "dd", "dt",
  ]
  private static let headingTags: Set<String> = ["h1", "h2", "h3", "h4", "h5", "h6"]
  private static let skipped: Set<String> = ["script", "style", "head", "title"]

  mutating func parse(_ html: String) {
    var index = html.startIndex
    var text = ""
    while index < html.endIndex {
      let character = html[index]
      guard character == "<" else {
        text.append(character)
        index = html.index(after: index)
        continue
      }
      flush(&text)
      if html[index...].hasPrefix("<!--") {
        if let end = html.range(of: "-->", range: index..<html.endIndex) { index = end.upperBound } else { break }
        continue
      }
      guard let close = html[index...].firstIndex(of: ">") else { break }
      let tag = String(html[html.index(after: index)..<close])
      index = html.index(after: close)
      let isClosing = tag.hasPrefix("/")
      let body = isClosing ? String(tag.dropFirst()) : tag
      let name = body.prefix { $0.isLetter || $0.isNumber }.lowercased()
      if !isClosing, Self.skipped.contains(name) {
        if let end = html.range(of: "</\(name)", options: .caseInsensitive, range: index..<html.endIndex),
          let after = html[end.upperBound...].firstIndex(of: ">")
        {
          index = html.index(after: after)
          continue
        }
        break
      }
      if name == "a" {
        if isClosing { closeLink() } else { openAnchor(body) }
      } else if Self.blockTags.contains(name) {
        endBlock()
        if !isClosing, Self.headingTags.contains(name) { currentIsHeading = true }
      }
    }
    flush(&text)
    endBlock()
  }

  private mutating func flush(_ text: inout String) {
    guard !text.isEmpty else { return }
    let decoded = HTMLText.decodeHTMLEntities(in: text)
    if openLink != nil { openLinkText += decoded } else { current += decoded }
    text = ""
  }

  private mutating func openAnchor(_ attributes: String) {
    closeLink()
    guard let href = Self.attribute("href", in: attributes), let url = URL(string: href),
      let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https"
    else { return }
    let number: Int
    if let existing = links.firstIndex(of: href) {
      number = existing + 1
    } else {
      links.append(href)
      number = links.count
    }
    openLink = number
    openLinkText = ""
  }

  private mutating func closeLink() {
    guard let number = openLink else { return }
    let text = MarkUpArticle.collapsed(openLinkText)
    let leads = openLinkText.first?.isWhitespace == true, trails = openLinkText.last?.isWhitespace == true
    openLink = nil
    openLinkText = ""
    guard !text.isEmpty else { return }
    // The spaces the link had and no others, so words touching it still read as they do on the page.
    current += (leads ? " " : "") + "\(text)⟦\(number)⟧" + (trails ? " " : "")
  }

  private mutating func endBlock() {
    closeLink()
    let text = MarkUpArticle.collapsed(current)
    if !text.isEmpty { blocks.append(.init(text: text, isHeading: currentIsHeading)) }
    current = ""
    currentIsHeading = false
  }

  static func attribute(_ name: String, in tag: String) -> String? {
    guard let range = tag.range(
      of: "(?i)\\b\(name)\\s*=\\s*(\"[^\"]*\"|'[^']*'|[^\\s>]+)", options: .regularExpression),
      let equals = tag[range].firstIndex(of: "=")
    else { return nil }
    var value = String(tag[tag.index(after: equals)..<range.upperBound]).trimmingCharacters(in: .whitespaces)
    if let first = value.first, first == "\"" || first == "'" { value = String(value.dropFirst().dropLast()) }
    return HTMLText.decodeHTMLEntities(in: value)
  }
}
