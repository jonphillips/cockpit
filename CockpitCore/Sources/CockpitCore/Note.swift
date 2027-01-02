import Foundation
import SQLiteData

/// A note always contains at least one nonblank field.
public struct NoteText: Equatable, Sendable {
  public let passage: String?
  public let words: String?

  public init?(passage: String?, words: String?) {
    func clean(_ value: String?) -> String? {
      guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
      return value
    }
    self.passage = clean(passage)
    self.words = clean(words)
    guard self.passage != nil || self.words != nil else { return nil }
  }
}

public struct NoteSource: Equatable, Sendable {
  public var contentPieceID: UUID?
  public var title: String?
  public var publisher: String?
  public var url: String?
  public var excludesPassageFromExport: Bool

  public init(contentPieceID: UUID? = nil, title: String? = nil, publisher: String? = nil,
    url: String? = nil, excludesPassageFromExport: Bool = false) {
    self.contentPieceID = contentPieceID
    self.title = title
    self.publisher = publisher
    self.url = url
    self.excludesPassageFromExport = excludesPassageFromExport
  }

  public init(row: ContentPieceReaderRequest.Row) {
    self.init(contentPieceID: row.id, title: row.title, publisher: row.publisher, url: row.canonicalURL,
      excludesPassageFromExport: row.mayBePrivatePage
        || (row.kind == .email && EmailTreatment.withholdsPassage(row.emailTreatment)))
  }
}

@Table("notes")
public struct Note: Equatable, Identifiable, Sendable {
  public let id: UUID
  public var contentPieceID: UUID?
  public var findID: UUID?
  public let passage: String?
  public let words: String?
  public var sourceTitle: String?
  public var sourcePublisher: String?
  public var sourceURL: String?
  public var linkURL: String?
  public var excludesPassageFromExport: Bool
  public let createdAt: Date
  public var updatedAt: Date

  public init(id: UUID, text: NoteText, source: NoteSource, findID: UUID?, linkURL: String? = nil, at date: Date) {
    self.id = id
    contentPieceID = source.contentPieceID
    self.findID = findID
    passage = text.passage
    words = text.words
    sourceTitle = source.title
    sourcePublisher = source.publisher
    sourceURL = source.url
    self.linkURL = linkURL
    excludesPassageFromExport = source.excludesPassageFromExport
    createdAt = date
    updatedAt = date
  }
}

extension Note {
  /// The piece it's linked to, and the one its web address would have: a note made without keeping the
  /// page has only the address.
  var sourcePieceIDs: Set<ContentPiece.ID> {
    var ids = Set([contentPieceID].compactMap { $0 })
    if let url = sourceURL.flatMap({ URL(string: $0) }), KeptPageOperations.isWebPage(url) {
      ids.insert(KeptPageOperations.pieceID(for: url))
    }
    return ids
  }
}

public enum NoteOperations {
  public static func add(_ text: NoteText, source: NoteSource = .init(), findID: UUID? = nil, linkURL: String? = nil,
    id: UUID, at date: Date, in db: Database) throws {
    let note = Note(id: id, text: text, source: source, findID: findID, linkURL: linkURL, at: date)
    try Note.insert { Note.Draft(note) }.execute(db)
  }

  public static func editWords(_ words: String?, for id: UUID, at date: Date, in db: Database) throws {
    guard let note = try Note.find(id).fetchOne(db),
      let text = NoteText(passage: note.passage, words: words) else { throw NoteFailure.empty }
    try Note.find(id).update {
      $0.words = #bind(text.words)
      $0.updatedAt = #bind(date)
    }.execute(db)
  }

  public enum NoteFailure: Error { case empty }

  /// Lossless: the note retains the passage independently of future Find refreshes. With nothing
  /// selected there is no passage to keep, so no note is made.
  @discardableResult
  public static func keepFind(name: String, kind: String, passage: String?, source: NoteSource,
    linkURL: String? = nil, noteID: UUID, at date: Date, in db: Database) throws -> PendingFind.ID {
    let text = NoteText(passage: passage, words: nil)
    guard let pieceID = source.contentPieceID else { throw NoteFailure.empty }
    let id = try keepOrJoinFind(
      name: name, kind: kind, descriptor: text?.passage ?? "", pieceID: pieceID, pageURL: source.url,
      linkURL: linkURL, hints: nil, in: db).id
    if let text { try add(text, source: source, findID: id, linkURL: linkURL, id: noteID, at: date, in: db) }
    return id
  }

  /// Keeps a Find confirmed, joining one already kept for this piece by the same kind and name. Shared by
  /// Keep as Find and Mark Up's Want, so both meet the same Find. It writes no note. `joined` says a live Find was
  /// already there.
  static func keepOrJoinFind(name: String, kind: String, descriptor: String, pieceID: ContentPiece.ID,
    pageURL: String?, linkURL: String?, hints: String?, in db: Database) throws -> (id: PendingFind.ID, joined: Bool) {
    guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      !kind.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw NoteFailure.empty }
    let normalize = ContentIdentity.normalizeText
    let matches = try PendingFind.where { $0.contentPieceID.eq(pieceID) }.order { $0.id }.fetchAll(db)
      .filter { normalize($0.kind) == normalize(kind) && normalize($0.name) == normalize(name) }
    let findURL = linkURL ?? pageURL
    let derivedID = PendingFindOperations.id(kind: kind, name: name, sourceURL: findURL, for: pieceID)
    // A dismissed Find is restored only when nothing else matches.
    let live = matches.filter { $0.state != .dismissed }
    let existing = live.first { $0.id == derivedID } ?? live.first
      ?? matches.first { $0.id == derivedID } ?? matches.first
    let id = existing?.id ?? derivedID
    // A refreshed Find can carry a new name under the ID its old one derived.
    if try PendingFind.find(id).fetchOne(db) != nil {
      try PendingFindOperations.confirm(id, in: db)
      // Joining keeps what the Find already had and adds what it lacked.
      if let existing, existing.hints == nil, let hints {
        try PendingFind.find(id).update { $0.hints = #bind(hints) }.execute(db)
      }
      if let existing, existing.descriptor.isEmpty, !descriptor.isEmpty {
        try PendingFind.find(id).update { $0.descriptor = #bind(descriptor) }.execute(db)
      }
    } else {
      try PendingFind.insert { PendingFind.Draft(PendingFind(id: id, contentPieceID: pieceID,
        kind: kind, name: name, descriptor: descriptor, rationale: "", sourceURL: findURL, hints: hints,
        state: .confirmed)) }.execute(db)
    }
    let existingHasChosenLink = try existing.map { find in
      try Note.where { $0.findID.eq(id) }.fetchAll(db).contains { $0.linkURL == find.sourceURL && $0.linkURL != nil }
    } ?? false
    if let existing, let findURL,
      existing.sourceURL == nil || (samePageAddress(existing.sourceURL, pageURL) && !existingHasChosenLink) {
      try PendingFind.find(id).update { $0.sourceURL = #bind(findURL) }.execute(db)
    }
    return (id, !live.isEmpty)
  }

  private static func samePageAddress(_ lhs: String?, _ rhs: String?) -> Bool {
    guard let lhs, let rhs else { return false }
    return lhs == rhs
  }
}
