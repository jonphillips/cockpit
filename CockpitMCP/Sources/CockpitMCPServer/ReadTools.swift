import CockpitCore
import Foundation
import MCPServerKit

/// One tool's answer. The server caps a result's size, so a list is cut to fit and says so.
struct ToolAnswer<Item: Encodable & Sendable>: Encodable, Sendable {
  var generatedAt: Date
  var ageMinutes: Int
  var device: String
  var items: [Item]
  var truncated: Bool
  var omittedCount: Int
}

enum ReadTools {
  private static let defaultLimit = 50
  private static let maxLimit = 200
  /// Well under the server's result cap, which counts the JSON again once escaped into the reply.
  private static let maxItemBytes = 100_000

  static func make(store: CockpitExportStore) -> [MCPTool] {
    [
      tool(
        "find_notes",
        "Search the owner's notes, newest first: highlighted passages and their own words. query matches the words, passage and source; leave it out to list the latest.",
        properties: ["query": "string", "limit": "integer"]
      ) { arguments in
        let snapshot = try await store.load()
        let notes = snapshot.value.notes.filter {
          arguments.matches([$0.words, $0.passage, $0.sourceTitle, $0.sourcePublisher])
        }
        return answer(snapshot, items: notes, limit: arguments.limit)
      },
      tool(
        "list_finds",
        "List things the owner kept as Finds, or sent to their New York list, by name. Filter with query or kind.",
        properties: ["query": "string", "kind": "string", "limit": "integer"]
      ) { arguments in
        let snapshot = try await store.load()
        let finds = snapshot.value.finds.filter {
          arguments.isKind($0.kind)
            && arguments.matches([$0.name, $0.kind, $0.details?.descriptor, $0.details?.sourceTitle])
        }
        return answer(snapshot, items: finds, limit: arguments.limit)
      },
      tool(
        "list_personal_knowledge",
        "List what the owner has explicitly taught Cockpit about themself. Filter with query, or kind: fact, taste or interest.",
        properties: ["query": "string", "kind": "string", "limit": "integer"]
      ) { arguments in
        let snapshot = try await store.load()
        let claims = snapshot.value.knowledge.filter {
          arguments.isKind($0.kind) && arguments.matches([$0.claim, $0.scope])
        }
        return answer(snapshot, items: claims, limit: arguments.limit ?? maxLimit)
      },
    ]
  }

  private static func answer<Item: Clippable>(
    _ snapshot: ExportSnapshot, items: [Item], limit: Int?
  ) -> MCPToolResult {
    let limit = min(max(limit ?? defaultLimit, 1), maxLimit)
    var included: [Item] = []
    var bytes = 0
    var shortened = false
    let encoder = JSONEncoder()
    for whole in items.prefix(limit) {
      let item = whole.clipped()
      bytes += (try? encoder.encode(item).count) ?? 0
      guard bytes <= maxItemBytes else { break }
      included.append(item)
      shortened = shortened || item != whole
    }
    return .json(ToolAnswer(
      generatedAt: snapshot.value.generatedAt, ageMinutes: snapshot.ageMinutes, device: snapshot.value.device,
      items: included, truncated: shortened || included.count < items.count,
      omittedCount: items.count - included.count))
  }

  private static func tool(
    _ name: String, _ description: String, properties: [String: String],
    handler: @escaping @Sendable (ToolArguments) async throws -> MCPToolResult
  ) -> MCPTool {
    MCPTool(
      name: name,
      description: description,
      inputSchema: .object([
        "type": .string("object"),
        "properties": .object(properties.mapValues { .object(["type": .string($0)]) }),
        "additionalProperties": .bool(false),
      ]),
      annotations: .init(readOnly: true, destructive: false, openWorld: false)
    ) { input in
      try await handler(ToolArguments(input))
    }
  }
}

struct ToolArguments: Sendable {
  var query: String?
  var kind: String?
  var limit: Int?

  init(_ input: MCPValue) {
    let values = input.objectValue ?? [:]
    query = values["query"]?.stringValue
    kind = values["kind"]?.stringValue
    if case let .integer(value) = values["limit"] { limit = value }
  }

  /// Every word of the query appears somewhere in the fields.
  func matches(_ fields: [String?]) -> Bool {
    let words = (query ?? "").split(whereSeparator: \.isWhitespace)
    let text = fields.compactMap { $0 }.joined(separator: " ")
    return words.allSatisfy { text.localizedStandardContains($0) }
  }

  func isKind(_ value: String) -> Bool {
    guard let kind, !kind.isEmpty else { return true }
    return value.localizedCaseInsensitiveCompare(kind) == .orderedSame
  }
}
