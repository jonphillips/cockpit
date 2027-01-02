import ChatAccessKit
import CockpitCore
import CockpitMCPServer
import Foundation
import MCPServerKit
import Testing

private let made = Date(timeIntervalSince1970: 1_000_000)

/// Invented people, publications and products: the repository is public.
private let fixture = CockpitChatExport(
  generatedAt: made,
  device: "iPad",
  notes: [
    .init(date: made, words: "Try in New York", passage: "A cedar soap", sourceTitle: "Issue 4"),
    .init(date: made, words: "Standalone thought"),
  ],
  finds: [
    .init(name: "Cedar soap", kind: "product", details: .init(status: .onNewYorkList, descriptor: "A bar")),
    .init(name: "Invented Bakery", kind: "place"),
    .init(name: "Cast iron pan", kind: "product", reference: "F-ABC123"),
    .init(name: "Linen apron", kind: "product", reference: "F-DEF456"),
  ],
  knowledge: [
    .init(kind: "taste", claim: "Likes cedar", date: made),
    .init(kind: "fact", claim: "Lives by the park", scope: "home", date: made),
  ])

struct CockpitMCPTests {
  @Test func offersThreeReadToolsAndOneThatOnlyStages() async throws {
    try await withServer { server in
      #expect(server.tools.map(\.name) == ["find_notes", "list_finds", "list_personal_knowledge", "stage_find_results"])
      let reads = server.tools.filter { $0.name != "stage_find_results" }
      #expect(reads.allSatisfy { $0.annotations.readOnly == true && $0.annotations.destructive == false })
      let write = try #require(server.tools.first { $0.name == "stage_find_results" })
      #expect(write.annotations.readOnly == false && write.annotations.destructive == false)
      let instructions = try #require(server.instructions)
      #expect(MCPServer.instructionsHeadStandsAlone(instructions))
    }
  }

  @Test func findNotesReturnsNotesAndSearchesThem() async throws {
    try await withServer { server in
      let all = try await call(server, "find_notes")
      #expect(all.device == "iPad")
      #expect(all.ageMinutes == 5)
      #expect(all.items.count == 2)
      #expect(all.truncated == false)

      let found = try await call(server, "find_notes", ["query": .string("soap new york")])
      #expect(found.items.map { $0["words"] } == [.string("Try in New York")])

      let limited = try await call(server, "find_notes", ["limit": .integer(1)])
      #expect(limited.items.count == 1)
      #expect(limited.omittedCount == 1)
    }
  }

  @Test func listFindsFiltersByKindAndKeepsABareFindBare() async throws {
    try await withServer { server in
      #expect(try await call(server, "list_finds").items.count == 4)
      let places = try await call(server, "list_finds", ["kind": .string("Place")])
      #expect(places.items == [["name": .string("Invented Bakery"), "kind": .string("place")]])
    }
  }

  @Test func listPersonalKnowledgeFiltersByKindAndQuery() async throws {
    try await withServer { server in
      #expect(try await call(server, "list_personal_knowledge").items.count == 2)
      let facts = try await call(server, "list_personal_knowledge", ["kind": .string("fact")])
      #expect(facts.items.map { $0["claim"] } == [.string("Lives by the park")])
      let cedar = try await call(server, "list_personal_knowledge", ["query": .string("cedar")])
      #expect(cedar.items.count == 1)
    }
  }

  @Test func aLongListIsCutToFit() async throws {
    var export = fixture
    export.notes = (0..<200).map { .init(date: made, words: "\($0) " + String(repeating: "word ", count: 400)) }
    try await withServer(data: try export.encoded()) { server in
      let answer = try await call(server, "find_notes", ["limit": .integer(200)])
      #expect(answer.truncated)
      #expect(!answer.items.isEmpty)
      #expect(answer.items.count + answer.omittedCount == 200)
    }
  }

  @Test func oneOversizedNoteComesBackAsAnExcerpt() async throws {
    var export = fixture
    export.notes = [.init(date: made, passage: String(repeating: "soap ", count: 30_000))]
    try await withServer(data: try export.encoded()) { server in
      let answer = try await call(server, "find_notes", ["query": .string("soap")])
      #expect(answer.items.count == 1)
      #expect(answer.truncated)
      #expect(answer.omittedCount == 0)
    }
  }

  @Test(arguments: ["find_notes", "list_finds"])
  func noErrorNamesAPathOnThisMac(tool: String) async throws {
    let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let result = try await result(CockpitMCPServer.make(home: home), tool)
    #expect(result.isError)
    #expect(!result.text.contains(home.lastPathComponent))
    #expect(!result.text.contains("/"))
  }

  @Test(arguments: [(2, "newer format"), (0, "older format")], ["find_notes", "list_finds", "list_personal_knowledge"])
  func anotherVersionIsAnError(version: (Int, String), tool: String) async throws {
    var export = fixture
    export.version = version.0
    try await withServer(data: try export.encoded()) { server in
      let result = try await result(server, tool)
      #expect(result.isError)
      #expect(result.text.contains(version.1))
    }
  }

  @Test func aNewerVersionWithAnotherShapeIsStillAVersionError() async throws {
    try await withServer(data: Data(#"{"version":2,"something":"else"}"#.utf8)) { server in
      let text = try await result(server, "find_notes").text
      #expect(text.contains("newer format"))
    }
  }

  @Test func noExportSaysHowToMakeOne() async throws {
    try await withServer(data: nil) { server in
      let result = try await result(server, "list_finds")
      #expect(result.isError)
      #expect(result.text.contains("Share with chat assistants"))
    }
  }

  // MARK: stage_find_results

  private let block = """
    CK-FINDS v1
    {"results":[{"ref":"F-ABC123","how":"in stock","shop":"Example Hardware","address":"12 Example St, New York","price":"$38"}]}
    """

  @Test func stagingKeepsTheAnswersInTheInboxForTheApp() async throws {
    try await withServer { server, folder in
      let result = try await result(server, "stage_find_results", ["text": .string(block)])
      #expect(!result.isError, "\(result.text)")
      #expect(result.text.contains("From Chat"))
      let files = try FileManager.default.contentsOfDirectory(atPath: folder.inboxURL.path).filter { $0.hasSuffix(".ckfinds") }
      #expect(files.count == 1)
      let text = try String(contentsOf: folder.inboxURL.appending(path: files[0]), encoding: .utf8)
      #expect(try FindChatResults.decode(text).answers.map(\.reference) == ["F-ABC123"])
    }
  }

  @Test(arguments: [
    ("not the format", "Start with the line CK-FINDS v1"),
    ("CK-FINDS v1\n{\"results\":[{\"ref\":\"F-ABC123\",\"how\":\"maybe\",\"shop\":\"X\"}]}", "Use exactly one of"),
    ("CK-FINDS v1\n{\"results\":[{\"ref\":\"F-999999\",\"how\":\"a guess\",\"shop\":\"X\"}]}", "Use only: F-ABC123, F-DEF456"),
  ])
  func aMistakeComesBackAsAnErrorAndStagesNothing(text: String, message: String) async throws {
    try await withServer { server, folder in
      let result = try await result(server, "stage_find_results", ["text": .string(text)])
      #expect(result.isError)
      #expect(result.text.contains(message), "\(result.text)")
      #expect(stagedFiles(in: folder).isEmpty)
    }
  }

  @Test func aFindWithNoReferenceCantBeAnswered() async throws {
    try await withServer { server, folder in
      let text = "CK-FINDS v1\n{\"results\":[{\"ref\":\"F-000000\",\"how\":\"a guess\",\"shop\":\"X\"}]}"
      let result = try await result(server, "stage_find_results", ["text": .string(text)])
      #expect(result.isError)
      #expect(stagedFiles(in: folder).isEmpty)
    }
  }

  @Test func noTextIsAnError() async throws {
    try await withServer { server in
      let result = try await result(server, "stage_find_results")
      #expect(result.isError)
    }
  }

  // MARK: Helpers

  private struct Answer: Decodable {
    var ageMinutes: Int
    var device: String
    var items: [[String: MCPValue]]
    var truncated: Bool
    var omittedCount: Int
  }

  private func withServer(
    data: Data? = try? fixture.encoded(), _ body: (MCPServer) async throws -> Void
  ) async throws {
    let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let container = ChatAccessHelperFolder.containerURL(for: CockpitChatExport.containerIdentifier, home: home)
    let folder = ChatAccessFolder(containerURL: container, isDevelopment: false)
    try FileManager.default.createDirectory(at: folder.exportsURL, withIntermediateDirectories: true)
    if let data { try data.write(to: folder.exportsURL.appending(path: "device.json")) }
    try await body(CockpitMCPServer.make(home: home, now: { made.addingTimeInterval(5 * 60) }))
  }

  private func stagedFiles(in folder: ChatAccessFolder) -> [String] {
    (try? FileManager.default.contentsOfDirectory(atPath: folder.inboxURL.path)) ?? []
  }

  private func withServer(
    data: Data? = try? fixture.encoded(), _ body: (MCPServer, ChatAccessFolder) async throws -> Void
  ) async throws {
    let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let container = ChatAccessHelperFolder.containerURL(for: CockpitChatExport.containerIdentifier, home: home)
    let folder = ChatAccessFolder(containerURL: container, isDevelopment: false)
    try FileManager.default.createDirectory(at: folder.exportsURL, withIntermediateDirectories: true)
    if let data { try data.write(to: folder.exportsURL.appending(path: "device.json")) }
    try await body(CockpitMCPServer.make(home: home, now: { made.addingTimeInterval(5 * 60) }), folder)
  }

  private func result(
    _ server: MCPServer, _ tool: String, _ arguments: [String: MCPValue] = [:]
  ) async throws -> (text: String, isError: Bool) {
    let request: MCPValue = .object([
      "jsonrpc": .string("2.0"), "id": .integer(1), "method": .string("tools/call"),
      "params": .object(["name": .string(tool), "arguments": .object(arguments)]),
    ])
    let line = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
    let response = try #require(await server.handle(line: line))
    let value = try JSONDecoder().decode(MCPValue.self, from: Data(response.utf8))
    let result = try #require(value.objectValue?["result"]?.objectValue)
    guard case let .array(content) = result["content"] else { throw CocoaError(.coderReadCorrupt) }
    let text = try #require(content.first?.objectValue?["text"]?.stringValue)
    return (text, result["isError"] == .bool(true))
  }

  private func call(
    _ server: MCPServer, _ tool: String, _ arguments: [String: MCPValue] = [:]
  ) async throws -> Answer {
    let result = try await result(server, tool, arguments)
    #expect(!result.isError, "\(result.text)")
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(Answer.self, from: Data(result.text.utf8))
  }
}
