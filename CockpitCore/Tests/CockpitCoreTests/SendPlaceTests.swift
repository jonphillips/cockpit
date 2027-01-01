@testable import CockpitCore
import Dependencies
import DependenciesTestSupport
import Foundation
import MapPlacesKit
import SQLiteData
import Testing

@Suite(.serialized, .dependencies {
  $0.uuid = .incrementing
  $0.date.now = Date(timeIntervalSince1970: 1_800_000_000)
  try $0.bootstrapDatabase()
})
@MainActor
struct SendPlaceTests {
  @Dependency(\.defaultDatabase) private var database

  private struct SearchFailure: Error, LocalizedError {
    var errorDescription: String? { "Maps is unavailable." }
  }

  nonisolated private static func place(_ name: String) -> MapPlace {
    MapPlace(id: UUID(), name: name, latitude: 40.7, longitude: -74, mapItemIdentifier: "id-\(name)")
  }

  private static func client(
    _ search: @escaping @Sendable (String) async throws -> [MapPlace]
  ) -> MapPlaceSearchClient {
    MapPlaceSearchClient(
      search: { query, _ in try await search(query) }, complete: { _, _ in [] }, resolve: { _ in nil })
  }

  @Test("Send Place is offered for pending and confirmed Finds, leading for place kinds, never for recipes")
  func offers() {
    for kind in ["place", "Restaurant", "bar", "cafe", "bakery", "hotel", "shop", "store", "museum", "gallery"] {
      #expect(SendPlaceOffer.offer(kind: kind, state: .pending) == .leading)
      #expect(SendPlaceOffer.offer(kind: kind, state: .confirmed) == .leading)
    }
    for kind in ["product", "other", "wine"] {
      #expect(SendPlaceOffer.offer(kind: kind, state: .confirmed) == .inMenu)
    }
    #expect(SendPlaceOffer.offer(kind: "recipe", state: .pending) == .none)
    for state in [PendingFindState.dismissed, .referred, .handedOff, .declined, .onErrandList] {
      #expect(SendPlaceOffer.offer(kind: "restaurant", state: state) == .none)
    }
  }

  @Test("The list model leads with Send Place for a place and only sheets offered Finds")
  func listModelOffer() async throws {
    let placeID = try await seedFind(kind: "restaurant", name: "Noble Street", state: .confirmed, suffix: 1)
    let recipeID = try await seedFind(kind: "recipe", name: "Stew", state: .confirmed, suffix: 2)
    let model = PendingFindListModel()
    await model.load()
    let place = try #require(model.rows.first { $0.id == placeID })
    let recipe = try #require(model.rows.first { $0.id == recipeID })
    #expect(model.sendPlaceOffer(for: place) == .leading)
    #expect(model.sendPlaceOffer(for: recipe) == .none)
    model.sendPlaceTapped(recipe)
    #expect(model.sendPlace == nil)
    model.sendPlaceTapped(place)
    #expect(model.sendPlace?.query == "Noble Street")
  }

  @Test("The query is prefilled with the Find's name and nothing is chosen, even with one result")
  func prefilledAndNeverAutoChosen() async {
    let model = withDependencies {
      $0.mapPlaceSearch = Self.client { query in [Self.place(query)] }
    } operation: {
      SendPlaceModel(subject: .init(findID: UUID(), name: "148 Noble Street", passage: "See 148 Noble Street"))
    }
    #expect(model.query == "148 Noble Street")
    #expect(model.passage == "See 148 Noble Street")
    await model.search()
    #expect(model.results.map(\.name) == ["148 Noble Street"])
    #expect(model.chosen == nil)
    let place = model.results[0]
    model.choose(place)
    #expect(model.chosen == place)
  }

  @Test("A failed search shows an error and can be retried")
  func failedSearchRetries() async {
    let attempts = LockIsolated(0)
    let model = withDependencies {
      $0.mapPlaceSearch = Self.client { query in
        let attempt = attempts.withValue { $0 += 1; return $0 }
        if attempt == 1 { throw SearchFailure() }
        return [Self.place(query)]
      }
    } operation: {
      SendPlaceModel(subject: .init(findID: UUID(), name: "Noma", passage: nil))
    }
    await model.search()
    #expect(model.phase == .failed("Maps is unavailable."))
    #expect(model.results.isEmpty)
    await model.search()
    #expect(model.phase == .searched)
    #expect(model.results.map(\.name) == ["Noma"])
  }

  @Test("Completing the share confirms a pending Find")
  func completingConfirmsPending() async throws {
    let id = try await seedFind(kind: "restaurant", name: "Noma", state: .pending, suffix: 3)
    let model = SendPlaceModel(subject: .init(findID: id, name: "Noma", passage: nil))
    model.choose(Self.place("Noma"))
    #expect(await model.shareFinished(completed: true))
    #expect(model.chosen == nil)
    #expect(try await state(of: id) == .confirmed)
  }

  @Test("Completing the share leaves a confirmed or further-along Find as it is")
  func completingLeavesOthers() async throws {
    for (suffix, start) in [(4, PendingFindState.confirmed), (5, .handedOff)] {
      let id = try await seedFind(kind: "restaurant", name: "Find \(suffix)", state: start, suffix: suffix)
      let model = SendPlaceModel(subject: .init(findID: id, name: "Find \(suffix)", passage: nil))
      await model.shareFinished(completed: true)
      #expect(try await state(of: id) == start)
    }
  }

  @Test("Cancelling the share writes nothing")
  func cancellingWritesNothing() async throws {
    let id = try await seedFind(kind: "restaurant", name: "Noma", state: .pending, suffix: 6)
    let model = SendPlaceModel(subject: .init(findID: id, name: "Noma", passage: nil))
    model.choose(Self.place("Noma"))
    #expect(await model.shareFinished(completed: false) == false)
    #expect(model.chosen == nil)
    #expect(try await state(of: id) == .pending)
  }

  @Test("A notice after Keep builds the sheet only for an offered kind")
  func noticeBuildsSheet() {
    let place = BrowserModel.Confirmation(
      message: "Kept as a Find.", findID: UUID(), findKind: "place", findName: "Noble", findPassage: "p")
    #expect(place.sendPlaceOffer == .leading)
    #expect(place.makeSendPlace()?.query == "Noble")
    let recipe = BrowserModel.Confirmation(message: "x", findID: UUID(), findKind: "recipe", findName: "Stew")
    #expect(recipe.makeSendPlace() == nil)
    #expect(BrowserModel.Confirmation(message: "x", findKind: "place").makeSendPlace() == nil)
  }

  @Test("Keeping a Find again after it was sent offers no second send")
  func keepingASentFindOffersNothing() async throws {
    let id = try await seedFind(kind: "place", name: "Noble", state: .onErrandList, suffix: 7)
    let pieceID = UUID(95_007)
    let model = NotesModel(pieceID: pieceID)
    let source = NoteSource(contentPieceID: pieceID)
    #expect(await model.keepFind(name: "Noble", kind: "place", passage: "Noble", source: source))
    #expect(model.lastKeptFind?.id == id)
    #expect(BrowserModel.Confirmation(kept: model.lastKeptFind, passage: "Noble").makeSendPlace() == nil)
    #expect(await model.keepFind(name: "Other", kind: "place", passage: "Other", source: source))
    #expect(BrowserModel.Confirmation(kept: model.lastKeptFind, passage: "Other").makeSendPlace()?.query == "Other")
  }

  private func state(of id: PendingFind.ID) async throws -> PendingFindState? {
    try await database.read { db in try PendingFind.find(id).fetchOne(db)?.state }
  }

  private func seedFind(kind: String, name: String, state: PendingFindState, suffix: Int) async throws
    -> PendingFind.ID
  {
    let pieceID = UUID(95_000 + suffix)
    let findID = UUID(95_500 + suffix)
    try await database.write { db in
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(
          id: pieceID, kind: .article, title: "Source", publisher: "Publisher", createdAt: .distantPast))
      }.execute(db)
      try PendingFind.insert {
        PendingFind.Draft(PendingFind(
          id: findID, contentPieceID: pieceID, kind: kind, name: name, descriptor: "", rationale: "",
          state: state))
      }.execute(db)
    }
    return findID
  }
}
