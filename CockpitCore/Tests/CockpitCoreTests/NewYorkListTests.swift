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

extension NewYorkListTests {
  @Test(arguments: [true, false]) @MainActor func settingsShowsTheChoiceWithoutAsking(hasAccess: Bool) {
    let model = withDependencies {
      $0.newYorkListClient = NewYorkListClient(
        hasAccess: { hasAccess },
        requestAccess: { Issue.record("Asked for access"); return false },
        lists: { [NewYorkList(id: "list", title: "Errands")] }, add: { _, _ in },
        selected: { "list" }, select: { _ in })
    } operation: { NewYorkListSettingsModel() }
    model.appeared()
    #expect(model.selected == "list")
    #expect(model.lists.map(\.id) == (hasAccess ? ["list"] : []))
  }
}

private actor PausedReminder {
  private var started = false
  private var waiting: CheckedContinuation<Void, Never>?
  private var release: CheckedContinuation<Void, Never>?
  private(set) var count = 0

  func add() async {
    count += 1
    started = true
    waiting?.resume()
    waiting = nil
    await withCheckedContinuation { release = $0 }
  }

  func waitForStart() async {
    if started { return }
    await withCheckedContinuation { waiting = $0 }
  }

  func finish() { release?.resume(); release = nil }
}

extension NewYorkListTests {
  @Test func concurrentTapDoesNotWriteTwice() async throws {
    let pieceID = UUID(), findID = UUID(), gate = PausedReminder()
    try await database.write { db in
      try ContentPiece.insert { ContentPiece.Draft(id: pieceID, kind: .article, title: "Source",
        publisher: "Example", canonicalURL: "https://example.com/source", createdAt: .distantPast) }.execute(db)
      try PendingFind.insert { PendingFind.Draft(PendingFind(id: findID, contentPieceID: pieceID,
        kind: "product", name: "Soap", descriptor: "Citrus", rationale: "")) }.execute(db)
    }
    let client = NewYorkListClient(requestAccess: { true }, lists: { [] },
      add: { reminder, _ in
        #expect(reminder.notes == "Citrus\nSource\nhttps://example.com/source")
        await gate.add()
      }, selected: { "list" }, select: { _ in })
    let sender = NewYorkListSender()
    let database = database
    let first = Task { try await sender.send(findID, client: client, database: database) }
    await gate.waitForStart()
    try await sender.send(findID, client: client, database: database)
    await gate.finish()
    try await first.value
    #expect(await gate.count == 1)
    try await database.write { db in
      try PendingFindOperations.confirm(findID, in: db)
      #expect(try PendingFind.find(findID).fetchOne(db)?.state == .onErrandList)
    }
  }
}
