import Foundation
import LLMClientKit

public enum MarkKind: String, Codable, CaseIterable, Sendable {
  case product, place, recipe, book, music, other
}

/// One item that survived checking. `quotes` are words found in the article; `link` is a real address.
public struct MarkUpItem: Equatable, Sendable {
  public var name: String
  public var kind: MarkKind
  public var quotes: [String]
  public var detail: String?
  public var why: String?
  public var linkNumber: Int?
  /// Order in the article, for a stable list.
  public var position: Int
}

public struct MarkUpPartResult: Equatable, Sendable {
  public var partIndex: Int
  public var items: [MarkUpItem]
  public var dropped: Int
  public var cost: Decimal?
  public var failure: String?
  public var didFail: Bool { failure != nil }
}

/// One paid call per part, made only when Jon taps (DECISIONS §50, JUDGMENT-CONTRACT § 9). It sends the
/// title, the publisher's name and the part's text, and nothing else.
public struct MarkUpEngine: Sendable {
  public static let promptVersion = "mark-up-v3"
  /// Parts in flight at once.
  static let concurrency = 4
  static let maxTokens = 16_000

  let modelClient: any ModelClient

  public init(modelClient: any ModelClient) { self.modelClient = modelClient }

  /// Runs every part, four at a time, reporting each as it finishes so marks can appear part by part.
  public func run(
    parts: [MarkUpPart], linkCount: Int, title: String, publisher: String,
    onPart: @escaping @Sendable (MarkUpPartResult) async -> Void
  ) async {
    var next = 0
    await withTaskGroup(of: MarkUpPartResult.self) { group in
      func start() {
        guard next < parts.count else { return }
        let part = parts[next]
        next += 1
        group.addTask { await markUp(part: part, linkCount: linkCount, title: title, publisher: publisher) }
      }
      for _ in 0..<min(Self.concurrency, parts.count) { start() }
      while let result = await group.next() {
        await onPart(result)
        start()
      }
    }
  }

  public func markUp(part: MarkUpPart, linkCount: Int, title: String, publisher: String) async -> MarkUpPartResult {
    do {
      let response = try await modelClient.completeStreaming(
        ModelRequest(
          tier: .frontier(.anthropic), system: Prompt.system,
          messages: [.init(role: .user, text: Prompt.make(part: part, title: title, publisher: publisher))],
          // Finding names needs little thought: `low` marked as much as `high` in half the time (eval-log).
          maxTokens: Self.maxTokens, reasoningEffort: .low,
          responseFormat: .jsonSchema(name: "cockpit_mark_up", schema: Prompt.schema)))
      guard let checked = Self.check(response.text, in: part, linkCount: linkCount) else {
        return MarkUpPartResult(
          partIndex: part.index, items: [], dropped: 0,
          cost: JudgmentCostEstimator.estimate(usage: response.usage, requestedProvider: .anthropic),
          failure: "The model's answer couldn't be read.")
      }
      return MarkUpPartResult(
        partIndex: part.index, items: checked.items, dropped: checked.dropped,
        cost: JudgmentCostEstimator.estimate(usage: response.usage, requestedProvider: .anthropic), failure: nil)
    } catch is CancellationError {
      return MarkUpPartResult(partIndex: part.index, items: [], dropped: 0, cost: nil, failure: "Cancelled.")
    } catch {
      return MarkUpPartResult(
        partIndex: part.index, items: [], dropped: 0, cost: nil, failure: error.localizedDescription)
    }
  }

  // MARK: Checking

  struct Raw: Decodable {
    var quote: String?
    var name: String?
    var kind: String?
    var detail: String?
    var why: String?
    var link: Int?
  }

  /// An item is kept only when its quote occurs in the part, whitespace collapsed, and its link number
  /// exists. Output cut off at the limit keeps the complete items before the cut.
  static func check(
    _ text: String, in part: MarkUpPart, linkCount: Int
  ) -> (items: [MarkUpItem], dropped: Int)? {
    let elements: [JSONValue]
    do {
      elements = try JudgmentEnvelope.elements(
        text, strict: {
          guard case let .object(fields) = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)),
            case let .array(items)? = fields["items"]
          else { throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "No items array")) }
          return items
        }, salvageKeys: ["items"])
    } catch {
      return nil
    }
    let haystack = MarkUpArticle.withoutMarkers(part.text).lowercased()
    var dropped = 0
    var items: [MarkUpItem] = []
    for (offset, element) in elements.enumerated() {
      guard let data = try? JSONEncoder().encode(element), let raw = try? JSONDecoder().decode(Raw.self, from: data),
        let quote = raw.quote.map(MarkUpArticle.collapsed), !quote.isEmpty,
        haystack.contains(quote.lowercased())
      else { dropped += 1; continue }
      if let link = raw.link, link < 1 || link > linkCount { dropped += 1; continue }
      let name = raw.name.map(MarkUpArticle.collapsed).flatMap { $0.isEmpty ? nil : $0 } ?? quote
      items.append(MarkUpItem(
        name: name, kind: raw.kind.flatMap(MarkKind.init(rawValue:)) ?? .other, quotes: [quote],
        detail: clean(raw.detail), why: clean(raw.why), linkNumber: raw.link,
        position: part.index * 10_000 + offset))
    }
    return (items, dropped)
  }

  private static func clean(_ text: String?) -> String? {
    guard let text = text.map(MarkUpArticle.collapsed), !text.isEmpty else { return nil }
    return text
  }

  /// The same kind and name twice is one item with both quotes.
  public static func merged(_ items: [MarkUpItem]) -> [MarkUpItem] {
    var byKey: [String: Int] = [:]
    var merged: [MarkUpItem] = []
    for item in items.sorted(by: { $0.position < $1.position }) {
      let key = item.kind.rawValue + "|" + ArticleMarkOperations.normalizedName(item.name)
      if let index = byKey[key] {
        merged[index].quotes += item.quotes
        merged[index].detail = merged[index].detail ?? item.detail
        merged[index].why = merged[index].why ?? item.why
        merged[index].linkNumber = merged[index].linkNumber ?? item.linkNumber
      } else {
        byKey[key] = merged.count
        merged.append(item)
      }
    }
    return merged
  }
}
