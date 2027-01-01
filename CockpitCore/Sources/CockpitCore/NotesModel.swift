import Dependencies
import Foundation
import Observation
import SQLiteData

public struct NotesRequest: CockpitFetchKeyRequest {
  public static let observedTables = ["notes", "contentPieces"]
  public var pieceID: UUID?
  public var search: String
  public init(pieceID: UUID? = nil, search: String = "") { self.pieceID = pieceID; self.search = search }

  public struct Value: Equatable, Sendable {
    public var notes: [Note] = []
    public var totalCount = 0
    public var availablePieces: Set<UUID> = []
    public init() {}
  }

  public func fetch(_ db: Database) throws -> Value {
    let scoped = try pieceID.map { id in try Note.where { $0.contentPieceID.eq(#bind(id)) }.fetchAll(db) }
      ?? Note.all.fetchAll(db)
    let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
    var result = Value()
    result.totalCount = scoped.count
    result.notes = scoped.filter { note in
      (query.isEmpty || [note.passage, note.words].compactMap { $0 }
          .contains { $0.localizedCaseInsensitiveContains(query) })
    }.sorted { $0.createdAt == $1.createdAt ? $0.id.uuidString < $1.id.uuidString : $0.createdAt > $1.createdAt }
    let ids = Set(result.notes.compactMap(\.contentPieceID))
    result.availablePieces = Set(try ContentPiece.where { $0.id.in(ids) }.select(\.id).fetchAll(db))
    return result
  }
}

@MainActor
@Observable
public final class NotesModel {
  @ObservationIgnored @Dependency(\.defaultDatabase) private var database
  @ObservationIgnored @Dependency(\.uuid) private var uuid
  @ObservationIgnored @Dependency(\.date.now) private var now
  @ObservationIgnored @CockpitFetch public var content = NotesRequest.Value()
  public let pieceID: UUID?
  public var search = ""
  public var errorMessage: String?
  /// The Find the last `keepFind` kept, in the state it has now: one already sent stays sent.
  public private(set) var lastKeptFind: PendingFind?

  public init(pieceID: UUID? = nil) {
    self.pieceID = pieceID
    _content = CockpitFetch(wrappedValue: .init(), NotesRequest(pieceID: pieceID))
  }

  public func searchChanged() async {
    do { try await $content.load(NotesRequest(pieceID: pieceID, search: search)) }
    catch is CancellationError {} catch { errorMessage = error.localizedDescription }
  }

  @discardableResult
  public func add(passage: String?, words: String?, source: NoteSource = .init(), linkURL: String? = nil) async -> Bool {
    guard let text = NoteText(passage: passage, words: words) else { return false }
    errorMessage = nil
    let id = uuid(), date = now
    do {
      try await database.write { db in
        try NoteOperations.add(text, source: source, linkURL: linkURL, id: id, at: date, in: db)
      }
      return true
    } catch { errorMessage = error.localizedDescription; return false }
  }

  public func keepFind(name: String, kind: String, passage: String?, source: NoteSource, linkURL: String? = nil) async -> Bool {
    errorMessage = nil
    lastKeptFind = nil
    let id = uuid(), date = now
    do {
      lastKeptFind = try await database.write { db in
        let findID = try NoteOperations.keepFind(name: name, kind: kind, passage: passage, source: source,
          linkURL: linkURL, noteID: id, at: date, in: db)
        return try PendingFind.find(findID).fetchOne(db)
      }
      return true
    } catch { errorMessage = error.localizedDescription; return false }
  }

  public func edit(_ id: UUID, words: String) async {
    let date = now
    do { try await database.write { db in try NoteOperations.editWords(words, for: id, at: date, in: db) }; errorMessage = nil }
    catch { errorMessage = error.localizedDescription }
  }

  public func delete(_ id: UUID) async {
    do { try await database.write { db in try Note.find(id).delete().execute(db) }; errorMessage = nil }
    catch { errorMessage = error.localizedDescription }
  }
}

extension NotesModel {
  public func beginTeaching(passage: String, source: NoteSource) async -> Bool {
    guard source.contentPieceID != nil else { return false }
    return await add(passage: passage, words: nil, source: source)
  }
}
