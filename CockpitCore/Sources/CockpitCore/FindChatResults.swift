import Foundation

/// How sure the chat is of a shop. A guess is never shown as more (DECISIONS §50).
public enum FindChatHow: String, Codable, CaseIterable, Sendable {
  case inStock = "in stock"
  case soldThere = "sold there"
  case aGuess = "a guess"
}

/// The `CK-FINDS v1` contract: what a chat says back about the Finds Jon handed it. The app's own decoder
/// checks it, whether it arrives by `stage_find_results` or by paste, so the two give the same result.
public struct FindChatResults: Equatable, Sendable {
  public static let marker = "CK-FINDS v1"

  public struct Answer: Equatable, Sendable {
    public var reference: String
    public var how: FindChatHow
    public var shop: String
    public var address: String?
    public var url: String?
    public var price: String?

    public init(
      reference: String, how: FindChatHow, shop: String, address: String? = nil, url: String? = nil,
      price: String? = nil
    ) {
      self.reference = reference
      self.how = how
      self.shop = shop
      self.address = address
      self.url = url
      self.price = price
    }
  }

  /// Every message names what to change, because the chat reads it and corrects itself.
  public enum Failure: LocalizedError, Equatable, Sendable {
    case missingMarker
    case otherVersion(String)
    case notJSON
    case noResults
    case missingField(reference: String, field: String)
    case unknownHow(reference: String, value: String)
    case badURL(reference: String)
    case duplicate(reference: String)
    case unknownReferences([String], known: [String])

    public var errorDescription: String? {
      switch self {
      case .missingMarker:
        "Start with the line \(FindChatResults.marker), then one JSON object: {\"results\":[{\"ref\":…,\"how\":…,\"shop\":…}]}."
      case let .otherVersion(line):
        "This is \"\(line)\", and Cockpit reads \(FindChatResults.marker). Use that exact first line."
      case .notJSON:
        "After \(FindChatResults.marker) put one JSON object: {\"results\":[{\"ref\":\"F-ABC123\",\"how\":\"in stock\",\"shop\":\"…\",\"address\":\"…\",\"url\":\"https://…\",\"price\":\"…\"}]}."
      case .noResults:
        "\"results\" is empty. Give one answer for each reference you were handed."
      case let .missingField(reference, field):
        "\(reference) has no \"\(field)\". Fill it in, or leave the reference out."
      case let .unknownHow(reference, value):
        "\(reference) says \"\(value)\" for \"how\". Use exactly one of: \(FindChatHow.allCases.map(\.rawValue).joined(separator: ", "))."
      case let .badURL(reference):
        "\(reference) has a \"url\" that isn't a web address. Use an https:// page, or leave it out."
      case let .duplicate(reference):
        "\(reference) appears more than once. Give one answer for each reference."
      case let .unknownReferences(references, known):
        "Cockpit wasn't handed \(references.joined(separator: ", ")). "
          + (known.isEmpty
            ? "It has no references to answer yet: ask Jon to Hand Off from Cockpit first."
            : "Use only: \(known.joined(separator: ", ")).")
      }
    }
  }

  public var answers: [Answer]

  public init(answers: [Answer]) { self.answers = answers }

  private struct Body: Decodable {
    struct Entry: Decodable {
      var ref: String?
      var how: String?
      var shop: String?
      var address: String?
      var url: String?
      var price: String?
    }
    var results: [Entry]?
  }

  /// Reads the marker line and the JSON after it. A chat's code fence around it is forgiven.
  public static func decode(_ text: String) throws -> Self {
    var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.hasPrefix("```") }
    while lines.first?.isEmpty == true { lines.removeFirst() }
    guard let first = lines.first, first.uppercased().hasPrefix("CK-FINDS") else { throw Failure.missingMarker }
    guard first == marker else { throw Failure.otherVersion(first) }
    let json = lines.dropFirst().joined(separator: "\n")
    guard let body = try? JSONDecoder().decode(Body.self, from: Data(json.utf8)), let entries = body.results
    else { throw Failure.notJSON }
    guard !entries.isEmpty else { throw Failure.noResults }
    var seen: Set<String> = []
    var answers: [Answer] = []
    for entry in entries {
      guard let reference = entry.ref?.trimmedNonEmpty?.uppercased() else {
        throw Failure.missingField(reference: "An answer", field: "ref")
      }
      guard seen.insert(reference).inserted else { throw Failure.duplicate(reference: reference) }
      guard let rawHow = entry.how?.trimmedNonEmpty else {
        throw Failure.missingField(reference: reference, field: "how")
      }
      guard let how = FindChatHow(rawValue: rawHow.lowercased()) else {
        throw Failure.unknownHow(reference: reference, value: rawHow)
      }
      guard let shop = entry.shop?.trimmedNonEmpty else {
        throw Failure.missingField(reference: reference, field: "shop")
      }
      var url: String?
      if let raw = entry.url?.trimmedNonEmpty {
        guard let parsed = URL(string: raw), ["http", "https"].contains(parsed.scheme?.lowercased()),
          parsed.host?.isEmpty == false
        else { throw Failure.badURL(reference: reference) }
        url = raw
      }
      answers.append(Answer(
        reference: reference, how: how, shop: clipped(shop)!, address: clipped(entry.address),
        url: url, price: clipped(entry.price)))
    }
    return Self(answers: answers)
  }

  /// Every reference must be one Jon handed off.
  public func validate(known: [String]) throws {
    let known = Set(known.map { $0.uppercased() })
    let unknown = answers.map(\.reference).filter { !known.contains($0) }
    guard unknown.isEmpty else { throw Failure.unknownReferences(unknown, known: known.sorted()) }
  }

  private static func clipped(_ value: String?) -> String? {
    value?.trimmedNonEmpty.map { String($0.prefix(500)) }
  }
}
