@testable import CockpitCore
import Dependencies
import DependenciesTestSupport
import Foundation
import SQLiteData
import Testing

private actor ReminderLog {
  var values: [NewYorkReminder] = []
  func append(_ value: NewYorkReminder) { values.append(value) }
}

@Suite(.serialized, .dependencies { try $0.bootstrapDatabase() })
struct NewYorkListTests {
  @Dependency(\.defaultDatabase) var database

  @Test func sendOnceAndPreserveOnFailure() async throws {
    let pieceID = UUID(), findID = UUID(), log = ReminderLog()
    try await database.write { db in
      try ContentPiece.insert { ContentPiece.Draft(id: pieceID, kind: .article, title: "Source",
        publisher: "Example", createdAt: .distantPast) }.execute(db)
      try PendingFind.insert { PendingFind.Draft(PendingFind(id: findID, contentPieceID: pieceID,
        kind: "product", name: "Soap", descriptor: "Citrus", rationale: "",
        sourceURL: "https://example.com", state: .confirmed)) }.execute(db)
    }
    let sender = NewYorkListSender()
    var client = NewYorkListClient(requestAccess: { true }, lists: { [] },
      add: { value, _ in await log.append(value) }, selected: { nil }, select: { _ in })
    do {
      try await sender.send(findID, client: client, database: database)
      Issue.record("Expected missing list")
    } catch NewYorkListFailure.noList {}
    client.selected = { "list" }
    client.add = { _, _ in throw NewYorkListFailure.missingList }
    do {
      try await sender.send(findID, client: client, database: database)
      Issue.record("Expected reminder failure")
    } catch NewYorkListFailure.missingList {}
    #expect(try await database.read { try PendingFind.find(findID).fetchOne($0)?.state } == .confirmed)
    client.add = { value, _ in await log.append(value) }
    try await sender.send(findID, client: client, database: database)
    try await sender.send(findID, client: client, database: database)
    let values = await log.values
    #expect(values.count == 1)
    #expect(values.first?.title == "Soap")
    #expect(values.first?.notes == "Citrus\nSource\nhttps://example.com")
    #expect(try await database.read { try PendingFind.find(findID).fetchOne($0)?.state } == .onErrandList)
  }

  @Test func deniedAccessDoesNotSend() async throws {
    let pieceID = UUID(), findID = UUID(), log = ReminderLog()
    try await database.write { db in
      try ContentPiece.insert { ContentPiece.Draft(id: pieceID, kind: .article, title: "Source",
        publisher: "Example", createdAt: .distantPast) }.execute(db)
      try PendingFind.insert { PendingFind.Draft(PendingFind(id: findID, contentPieceID: pieceID,
        kind: "product", name: "Soap", descriptor: "", rationale: "")) }.execute(db)
    }
    let client = NewYorkListClient(hasAccess: { false }, requestAccess: { false }, lists: { [] },
      add: { value, _ in await log.append(value) }, selected: { "list" }, select: { _ in })
    do {
      try await NewYorkListSender().send(findID, client: client, database: database)
      Issue.record("Expected denied access")
    } catch NewYorkListFailure.accessDenied {}
    #expect(await log.values.isEmpty)
    #expect(try await database.read { try PendingFind.find(findID).fetchOne($0)?.state } == .pending)
  }
}
