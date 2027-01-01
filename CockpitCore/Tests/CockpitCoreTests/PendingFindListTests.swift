@testable import CockpitCore
import Dependencies
import DependenciesTestSupport
import Foundation
import SQLiteData
import Testing

@Suite(.serialized, .dependencies {
  $0.uuid = .incrementing
  $0.date.now = Date(timeIntervalSince1970: 1_800_000_000)
  try $0.bootstrapDatabase()
})
@MainActor
struct PendingFindListTests {
  @Dependency(\.defaultDatabase) private var database

  @Test("Find list groups states, sorts by source date with created fallback, and hides dismissed")
  func groupsAndSortsRows() async throws {
    let base = Date(timeIntervalSince1970: 1_800_000_000)
    let entries: [(UInt64, String, Date?, Date, PendingFindState)] = [
      (91_001, "Older", base.addingTimeInterval(-100), base, .pending),
      (91_002, "Fallback", nil, base.addingTimeInterval(100), .pending),
      (91_003, "Alpha", base, base, .pending),
      (91_004, "Beta", base, base, .pending),
      (91_005, "Saved", base.addingTimeInterval(150), base, .confirmed),
      (91_006, "Referred", base.addingTimeInterval(-300), base, .referred),
      (91_007, "Added", base.addingTimeInterval(-400), base, .handedOff),
      (91_008, "Declined", base.addingTimeInterval(-500), base, .declined),
      (91_009, "Hidden", base.addingTimeInterval(200), base, .dismissed)
    ]
    try await seed(entries)

    let visible = try await database.read { db in try PendingFindListRequest().fetch(db).rows }
    #expect(visible.map(\.name) == ["Saved", "Fallback", "Alpha", "Beta", "Older", "Referred", "Added", "Declined"])
    #expect(!visible.contains { $0.state == .dismissed })
    #expect(visible.first?.section == .saved)

    let model = PendingFindListModel()
    await model.load()
    #expect(model.needsDecisionRows.map(\.name) == ["Fallback", "Alpha", "Beta", "Older"])
    #expect(model.savedRows.map(\.name) == ["Saved", "Referred"])
    #expect(model.resolvedRows.map(\.name) == ["Added", "Declined"])
    #expect(model.dismissedRows.isEmpty)

    let includingDismissed = try await database.read { db in
      try PendingFindListRequest(showDismissed: true).fetch(db).rows
    }
    #expect(includingDismissed.first?.name == "Hidden")
    #expect(includingDismissed.first?.section == .dismissed)
  }

  @Test("Saving a dismissed Find restores it to Saved")
  func savesDismissedFind() async throws {
    let pieceID = UUID(92_001)
    let findID = UUID(92_002)
    let date = Date(timeIntervalSince1970: 1_800_000_000)
    try await database.write { db in
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(
          id: pieceID, kind: .article, title: "Source", publisher: "Publisher", createdAt: date))
      }.execute(db)
      try PendingFind.insert {
        PendingFind.Draft(PendingFind(
          id: findID, contentPieceID: pieceID, kind: "restaurant", name: "Place",
          descriptor: "", rationale: "", state: .dismissed))
      }.execute(db)
    }

    let model = PendingFindListModel()
    model.setShowDismissed(true)
    await model.load()
    #expect(model.dismissedRows.map(\.id) == [findID])
    await model.confirm(findID)
    #expect(model.savedRows.map(\.id) == [findID])
    #expect(model.dismissedRows.isEmpty)
  }

  @Test("Web-only Finds open Find details and carry page privacy; delivered Finds keep the Reader")
  func routesFindDetailsByLocalArtifacts() async throws {
    let webPiece = UUID(92_301), webFind = UUID(92_302)
    let streamPiece = UUID(92_303), streamFind = UUID(92_304)
    let date = Date(timeIntervalSince1970: 1_800_000_000)
    let pageURL = "https://example.com/kept"
    try await database.write { db in
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(id: webPiece, kind: .article, title: "Kept page",
          publisher: "Example", canonicalURL: pageURL, createdAt: date))
      }.execute(db)
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(id: streamPiece, kind: .article, title: "Stream story",
          publisher: "Example", createdAt: date))
      }.execute(db)
      try Artifact.insert { Artifact.Draft(Artifact(id: UUID(), transport: .web,
        canonicalURL: pageURL, acquiredAt: date, contentPieceID: webPiece)) }.execute(db)
      try Artifact.insert { Artifact.Draft(Artifact(id: UUID(), transport: .rss,
        acquiredAt: date, contentPieceID: streamPiece)) }.execute(db)
      try PendingFind.insert { PendingFind.Draft(PendingFind(id: webFind, contentPieceID: webPiece,
        kind: "place", name: "Noble Street", descriptor: "148 Noble Street", rationale: "")) }.execute(db)
      try PendingFind.insert { PendingFind.Draft(PendingFind(id: streamFind, contentPieceID: streamPiece,
        kind: "place", name: "Market Street", descriptor: "", rationale: "")) }.execute(db)
      try NoteOperations.add(NoteText(passage: "148 Noble Street", words: nil)!,
        source: .init(contentPieceID: webPiece, url: pageURL, excludesPassageFromExport: true),
        findID: webFind, linkURL: "https://example.com/place", id: UUID(), at: date, in: db)
    }

    let model = PendingFindListModel()
    await model.load()
    model.select(webFind)
    guard case let .find(webRow)? = model.selectedDetail else {
      Issue.record("A web-only Find should open its detail")
      return
    }
    #expect(webRow.passage == "148 Noble Street")
    #expect(webRow.linkURL == "https://example.com/place")
    #expect(webRow.mayBePrivatePage)
    model.openPageTapped(webRow)
    #expect(model.browser?.startURL?.absoluteString == pageURL)
    #expect(model.browser?.excludesPassageFromExport == true)
    model.openLinkTapped(webRow)
    #expect(model.browser?.startURL?.absoluteString == "https://example.com/place")
    #expect(model.browser?.excludesPassageFromExport == true)
    #expect(PendingFindListRequest.observedTables.contains("notes"))
    model.select(streamFind)
    guard case let .reader(contentPieceID)? = model.selectedDetail else {
      Issue.record("A stream Find should open the Reader")
      return
    }
    #expect(contentPieceID == streamPiece)
  }

  @Test("Dismiss All changes only displayed pending IDs and Undo skips Finds already saved")
  func dismissAllAndUndo() async throws {
    let ids = [UUID(92_101), UUID(92_102), UUID(92_103)]
    let pieceIDs = [UUID(92_111), UUID(92_112), UUID(92_113)]
    try await database.write { db in
      for index in ids.indices {
        try ContentPiece.insert {
          ContentPiece.Draft(ContentPiece(
            id: pieceIDs[index], kind: .article, title: "Source \(index)", publisher: "Publisher",
            createdAt: .distantPast))
        }.execute(db)
        try PendingFind.insert {
          PendingFind.Draft(PendingFind(
            id: ids[index], contentPieceID: pieceIDs[index], kind: "restaurant",
            name: "Find \(index)", descriptor: "", rationale: ""))
        }.execute(db)
      }
    }

    let model = PendingFindListModel()
    await model.load()
    #expect(model.needsDecisionCount == 3)
    model.select(ids[0])
    await model.dismissAll([ids[0], ids[1]])
    #expect(model.needsDecisionRows.map(\.id) == [ids[2]])
    #expect(model.dismissedRows.isEmpty)
    #expect(model.selectedFindID == nil)
    #expect(model.undoBatch?.count == 2)

    try await database.write { db in try PendingFindOperations.confirm(ids[1], in: db) }
    await model.undoDismissAll()
    let states = try await database.read { db in
      try ids.map { id in try #require(PendingFind.find(id).fetchOne(db)?.state) }
    }
    #expect(states == [.pending, .confirmed, .pending])
    #expect(model.undoBatch == nil)
  }

  @Test("Another Find decision forgets the Dismiss All batch")
  func anotherDecisionForgetsBatch() async throws {
    let first = try await seedOfferFind("batch-first", treatment: .newsletter)
    let second = try await seedOfferFind("batch-second", treatment: .newsletter)
    let model = PendingFindListModel()
    await model.load()
    let ids = model.needsDecisionRows
      .filter { $0.contentPieceID == first || $0.contentPieceID == second }.map(\.id)

    await model.dismissAll(ids)
    #expect(model.undoBatch?.count == 2)
    await model.confirm(ids[0])
    #expect(model.undoBatch == nil)
  }

  @Test("Needs a decision count follows an offer as it leaves Today")
  func needsDecisionCountFollowsTodayMembership() async throws {
    let pieceID = try await seedOfferFind("counted-offer")
    let model = PendingFindListModel()
    await model.load()
    #expect(model.needsDecisionCount == 1)

    try await database.write { db in
      try TodayAttentionOperations.clear(pieceID, at: .distantPast, in: db)
    }
    await model.load()
    #expect(model.needsDecisionCount == 0)
    #expect(model.rows.isEmpty)
  }

  @Test("Undismiss permits dismissed only")
  func undismissIsGuarded() async throws {
    let states: [PendingFindState] = [.pending, .confirmed, .referred, .handedOff, .onErrandList, .declined, .dismissed]
    let ids = states.map { _ in UUID() }
    try await database.write { db in
      for (index, state) in states.enumerated() {
        let pieceID = UUID()
        try ContentPiece.insert {
          ContentPiece.Draft(ContentPiece(
            id: pieceID, kind: .article, title: "Source", publisher: "Publisher", createdAt: .distantPast))
        }.execute(db)
        try PendingFind.insert {
          PendingFind.Draft(PendingFind(
            id: ids[index], contentPieceID: pieceID, kind: "restaurant", name: "Find",
            descriptor: "", rationale: "", state: state))
        }.execute(db)
        if state == .dismissed {
          try PendingFindOperations.undismiss(ids[index], in: db)
        } else {
          #expect(throws: PendingFindOperations.Failure.cannotUndismiss) {
            try PendingFindOperations.undismiss(ids[index], in: db)
          }
        }
      }
    }
  }

  @Test("Keep never takes back a Find that was sent", arguments: [
    (PendingFindState.pending, PendingFindState.confirmed), (.confirmed, .confirmed), (.dismissed, .confirmed),
    (.declined, .confirmed), (.referred, .referred), (.handedOff, .handedOff), (.onErrandList, .onErrandList),
  ])
  func confirmIsGuarded(state: PendingFindState, expected: PendingFindState) async throws {
    let id = UUID(), pieceID = UUID()
    try await database.write { db in
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(
          id: pieceID, kind: .article, title: "Source", publisher: "Publisher", createdAt: .distantPast))
      }.execute(db)
      try PendingFind.insert {
        PendingFind.Draft(PendingFind(
          id: id, contentPieceID: pieceID, kind: "product", name: "Find",
          descriptor: "", rationale: "", state: state))
      }.execute(db)
      try PendingFindOperations.confirm(id, in: db)
      #expect(try PendingFind.find(id).fetchOne(db)?.state == expected)
    }
  }

  @Test("Find rows share the Process source label rule and include the source title")
  func sourceLabels() async throws {
    let date = Date(timeIntervalSince1970: 1_800_000_000)
    let streamID = UUID(92_201)
    let streamPieceID = UUID(92_202)
    let gmailPieceID = UUID(92_203)
    try await database.write { db in
      try Stream.insert {
        Stream.Draft(Stream(
          id: streamID, name: "Eater NY", publisher: "Eater", transport: .rss,
          locator: "https://example.com/feed"))
      }.execute(db)
      for (pieceID, title, publisher, id) in [
        (streamPieceID, "The 12 best new restaurants", "Eater", UUID(92_204)),
        (gmailPieceID, "A newsletter issue", "\"Jane Example\" <jane@example.com>", UUID(92_205))
      ] {
        try ContentPiece.insert {
          ContentPiece.Draft(ContentPiece(
            id: pieceID, kind: .newsletter, title: title, publisher: publisher,
            publishedAt: date, createdAt: date))
        }.execute(db)
        if pieceID == streamPieceID {
          try Artifact.insert {
            Artifact.Draft(Artifact(
              id: UUID(), streamID: streamID, transport: .rss, acquiredAt: date, contentPieceID: pieceID))
          }.execute(db)
        }
        try PendingFind.insert {
          PendingFind.Draft(PendingFind(
            id: id, contentPieceID: pieceID, kind: "restaurant", name: "Find",
            descriptor: "", rationale: ""))
        }.execute(db)
      }
    }

    let rows = try await database.read { db in try PendingFindListRequest().fetch(db).rows }
    let streamRow = try #require(rows.first { $0.contentPieceID == streamPieceID })
    let gmailRow = try #require(rows.first { $0.contentPieceID == gmailPieceID })
    #expect(streamRow.sourceLabel == "Eater NY")
    #expect(streamRow.title == "The 12 best new restaurants")
    #expect(gmailRow.sourceLabel == "Jane Example")
    #expect(gmailRow.title == "A newsletter issue")
  }

  @Test("Offer proposals follow Today membership while other Find states stay independent")
  func offerProposalFollowsTodayMembership() async throws {
    let offerIDs = try await seedOfferFinds(["trash", "archive", "clear", "departed", "leave", "undo"])
    let newsletterID = try await seedOfferFind("newsletter", treatment: .newsletter)
    let savedOfferID = try await seedOfferFind("saved", state: .confirmed)

    try await database.write { db in
      for suffix in ["trash", "archive"] {
        let operation: GmailDispositionOperation = suffix == "trash" ? .trash : .archive
        try GmailDispositionLogEntry.insert {
          GmailDispositionLogEntry.Draft(GmailDispositionLogEntry(
            id: UUID(), providerID: Self.providerID(suffix), operation: operation, appliedAt: .distantPast))
        }.execute(db)
      }
      try TodayAttentionOperations.clear(offerIDs["clear"]!, at: .distantPast, in: db)
      try TodayAttentionOperations.clearDeparted(
        providerIDs: [Self.providerID("departed")], at: .distantPast, in: db)
      try GmailDispositionLogEntry.insert {
        GmailDispositionLogEntry.Draft(GmailDispositionLogEntry(
          id: UUID(), providerID: Self.providerID("undo"), operation: .trash,
          appliedAt: .distantPast, reversedAt: Date()))
      }.execute(db)
      try TodayAttentionOperations.clear(newsletterID, at: .distantPast, in: db)
      try GmailDispositionLogEntry.insert {
        GmailDispositionLogEntry.Draft(GmailDispositionLogEntry(
          id: UUID(), providerID: Self.providerID("saved"), operation: .trash, appliedAt: .distantPast))
      }.execute(db)
    }

    let visible = try await database.read { db in try PendingFindListRequest().fetch(db).rows }
    for suffix in ["trash", "archive", "clear", "departed"] {
      #expect(visible.first { $0.contentPieceID == offerIDs[suffix] } == nil)
    }
    #expect(visible.first { $0.contentPieceID == offerIDs["leave"] }?.section == .needsDecision)
    #expect(visible.first { $0.contentPieceID == offerIDs["undo"] }?.section == .needsDecision)
    #expect(visible.first { $0.contentPieceID == newsletterID }?.section == .needsDecision)
    #expect(visible.first { $0.contentPieceID == savedOfferID }?.section == .saved)

    let all = try await database.read { db in try PendingFindListRequest(showDismissed: true).fetch(db).rows }
    for suffix in ["trash", "archive", "clear", "departed"] {
      let row = try #require(all.first { $0.contentPieceID == offerIDs[suffix] })
      #expect(row.section == .dismissed)
      #expect(row.state == .pending)
    }

    let model = PendingFindListModel()
    model.setShowDismissed(true)
    await model.load()
    let passed = try #require(model.dismissedRows.first { $0.contentPieceID == offerIDs["trash"] })
    await model.confirm(passed.id)
    #expect(model.savedRows.contains { $0.id == passed.id })
  }

  private func seedOfferFinds(_ suffixes: [String]) async throws -> [String: ContentPiece.ID] {
    var result: [String: ContentPiece.ID] = [:]
    for suffix in suffixes { result[suffix] = try await seedOfferFind(suffix) }
    return result
  }

  private func seedOfferFind(
    _ suffix: String,
    treatment: EmailTreatment = .offer,
    state: PendingFindState = .pending
  ) async throws -> ContentPiece.ID {
    let pieceID = UUID()
    let findID = UUID()
    try await database.write { db in
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(
          id: pieceID, kind: .email, title: suffix, creator: "sender-\(suffix)@example.com",
          publisher: "Sender", emailTreatment: treatment, createdAt: .distantPast))
      }.execute(db)
      try Artifact.insert {
        Artifact.Draft(Artifact(
          id: UUID(), transport: .gmail, providerID: Self.providerID(suffix),
          acquiredAt: .distantPast, contentPieceID: pieceID))
      }.execute(db)
      try PendingFind.insert {
        PendingFind.Draft(PendingFind(
          id: findID, contentPieceID: pieceID, kind: "recipe", name: suffix,
          descriptor: "", rationale: "", state: state))
      }.execute(db)
    }
    return pieceID
  }

  nonisolated private static func providerID(_ suffix: String) -> String {
    "gmail:jon@example.com:message:pending-find-\(suffix)"
  }

  private func seed(
    _ entries: [(UInt64, String, Date?, Date, PendingFindState)]
  ) async throws {
    try await database.write { db in
      for (rawID, name, publishedAt, createdAt, state) in entries {
        let pieceID = UUID(Int(rawID))
        try ContentPiece.insert {
          ContentPiece.Draft(ContentPiece(
            id: pieceID, kind: .article, title: "Source", publisher: "Publisher",
            publishedAt: publishedAt, createdAt: createdAt))
        }.execute(db)
        try PendingFind.insert {
          PendingFind.Draft(PendingFind(
            id: UUID(Int(rawID + 100)), contentPieceID: pieceID, kind: "restaurant", name: name,
            descriptor: "", rationale: "", state: state))
        }.execute(db)
      }
    }
  }
}
