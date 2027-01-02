import Foundation
import GRDB
import SQLiteData

public enum MarkDecision: String, Codable, QueryBindable, Sendable {
  case undecided, wanted, skipped
}

/// One article's Mark Up run: device-local, not synced, not in the shareable graph (DECISIONS §50).
@Table("articleMarkUps")
public struct ArticleMarkUp: Equatable, Identifiable, Sendable {
  @Column(primaryKey: true) public let contentPieceID: ContentPiece.ID
  public var markedAt: Date
  public var promptVersion: String
  public var model: String
  /// US dollars, from Cockpit's price sheet.
  public var cost: Double
  public var partsTotal: Int
  /// JSON array of the parts whose answers are saved. Every other part is still owed.
  public var finishedPartsJSON: String
  /// Which text the parts were cut from.
  public var sourceKey: String
  /// Why the last part to fail did.
  public var failure: String?
  public var itemsDropped: Int
  public var wasCut: Bool
  /// Hide Marks keeps the run and stops painting.
  public var isShown: Bool
  public var id: ContentPiece.ID { contentPieceID }

  public var finishedParts: Set<Int> {
    (try? JSONDecoder().decode(Set<Int>.self, from: Data(finishedPartsJSON.utf8))) ?? []
  }
  public var isFinished: Bool { finishedParts.count >= partsTotal }
}

/// A recommendation the model named and the article confirmed. Device-local like its run.
@Table("articleMarks")
public struct ArticleMark: Equatable, Identifiable, Sendable {
  public let id: UUID
  public var contentPieceID: ContentPiece.ID
  public var position: Int
  public var name: String
  public var kind: MarkKind
  /// JSON array of the words found in the article.
  public var quotesJSON: String
  public var detail: String?
  public var why: String?
  public var linkURL: String?
  public var decision: MarkDecision
  /// The Find Want made, so wanting it again can take it back. Nil when Want joined one already kept.
  public var findID: PendingFind.ID?

  public var quotes: [String] {
    (try? JSONDecoder().decode([String].self, from: Data(quotesJSON.utf8))) ?? []
  }
}

extension MarkKind: QueryBindable {}

public enum MarkChoice: Sendable { case want, skip }

public enum ArticleMarkOperations {
  /// A derived identity: the same kind and name in one article is one mark.
  public static func markID(pieceID: ContentPiece.ID, kind: MarkKind, name: String) -> UUID {
    SettingIdentity.id("articleMarks", "\(pieceID.uuidString)|\(kind.rawValue)|\(normalizedName(name))")
  }

  static func normalizedName(_ name: String) -> String {
    let folded = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
    let letters = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
    return MarkUpArticle.collapsed(String(letters))
  }

  /// Starts a run. The marks from the last one stay until this one has something to replace them with.
  public static func begin(
    pieceID: ContentPiece.ID, partsTotal: Int, wasCut: Bool, sourceKey: String, model: String, at date: Date,
    in db: Database
  ) throws {
    try ArticleMarkUp.find(pieceID).delete().execute(db)
    try ArticleMarkUp.insert {
      ArticleMarkUp(
        contentPieceID: pieceID, markedAt: date, promptVersion: MarkUpEngine.promptVersion, model: model,
        cost: 0, partsTotal: partsTotal, finishedPartsJSON: "[]", sourceKey: sourceKey, failure: nil,
        itemsDropped: 0, wasCut: wasCut, isShown: true)
    }.execute(db)
  }

  /// Saves one part as it finishes. The first to succeed clears the last run's undecided marks. A mark that
  /// already exists (decided, or from another part) keeps its decision and gains the new quotes.
  public static func save(
    _ result: MarkUpPartResult, links: [String], pieceID: ContentPiece.ID, in db: Database
  ) throws {
    guard let run = try ArticleMarkUp.find(pieceID).fetchOne(db) else { return }
    let cost = run.cost + (result.cost.map { NSDecimalNumber(decimal: $0).doubleValue } ?? 0)
    if let failure = result.failure {
      try ArticleMarkUp.find(pieceID).update {
        $0.cost = #bind(cost)
        $0.failure = #bind(failure)
      }.execute(db)
      return
    }
    if run.finishedParts.isEmpty {
      try ArticleMark.where { $0.contentPieceID.eq(pieceID) && $0.decision.eq(MarkDecision.undecided) }
        .delete().execute(db)
    }
    for item in MarkUpEngine.merged(result.items) {
      let id = markID(pieceID: pieceID, kind: item.kind, name: item.name)
      let url = item.linkNumber.flatMap { links.indices.contains($0 - 1) ? links[$0 - 1] : nil }
      if var existing = try ArticleMark.find(id).fetchOne(db) {
        var quotes = existing.quotes
        for quote in item.quotes where !quotes.contains(quote) { quotes.append(quote) }
        existing.quotesJSON = encode(quotes)
        try ArticleMark.find(id).update {
          $0.quotesJSON = #bind(existing.quotesJSON)
          $0.detail = #bind(existing.detail ?? item.detail)
          $0.why = #bind(existing.why ?? item.why)
          $0.linkURL = #bind(existing.linkURL ?? url)
        }.execute(db)
      } else {
        try ArticleMark.insert {
          ArticleMark(
            id: id, contentPieceID: pieceID, position: item.position, name: item.name, kind: item.kind,
            quotesJSON: encode(item.quotes), detail: item.detail, why: item.why, linkURL: url,
            decision: .undecided)
        }.execute(db)
      }
    }
    let finished = run.finishedParts.union([result.partIndex]).sorted()
    let finishedJSON = String(decoding: try JSONEncoder().encode(finished), as: UTF8.self)
    try ArticleMarkUp.find(pieceID).update {
      $0.cost = #bind(cost)
      $0.finishedPartsJSON = #bind(finishedJSON)
      $0.itemsDropped += #bind(result.dropped)
    }.execute(db)
  }

  /// Jon's tap on a card. Want keeps a confirmed Find (joining one already kept by hand) and writes no note: a
  /// note is Jon's own record and no model writes one (§47). Wanting again takes it back, dismissing a Find Want
  /// made unless it has been sent or has a note. Skip clears the mark, and skipping a wanted mark takes the Want back first.
  /// Skipping again restores it.
  public static func decide(_ choice: MarkChoice, markID: UUID, in db: Database) throws {
    guard let mark = try ArticleMark.find(markID).fetchOne(db) else { return }
    let next: MarkDecision
    switch (choice, mark.decision) {
    case (.want, .wanted):
      try takeBackFind(of: mark, in: db)
      next = .undecided
    case (.want, _):
      let piece = try ContentPiece.find(mark.contentPieceID).fetchOne(db)
      let descriptor = [mark.detail, mark.why].compactMap { $0 }.joined(separator: ". ")
      let hints = mark.quotes.first.map { quote in
        String(decoding: (try? JSONEncoder().encode(["quote": quote])) ?? Data(), as: UTF8.self)
      }
      let kept = try NoteOperations.keepOrJoinFind(
        name: mark.name, kind: mark.kind.rawValue, descriptor: descriptor, pieceID: mark.contentPieceID,
        pageURL: piece?.canonicalURL, linkURL: mark.linkURL, hints: hints, in: db)
      let made = kept.joined ? nil : kept.id
      try ArticleMark.find(markID).update { $0.findID = #bind(made) }.execute(db)
      next = .wanted
    case (.skip, .wanted):
      try takeBackFind(of: mark, in: db)
      next = .skipped
    case (.skip, .skipped):
      next = .undecided
    case (.skip, .undecided):
      next = .skipped
    }
    try ArticleMark.find(markID).update { $0.decision = #bind(next) }.execute(db)
  }

  private static func takeBackFind(of mark: ArticleMark, in db: Database) throws {
    guard let findID = mark.findID, let find = try PendingFind.find(findID).fetchOne(db),
      find.state == .pending || find.state == .confirmed,
      // A note on it is Jon's own record, so the Find is now his to dismiss.
      try Note.where({ $0.findID.eq(findID) }).fetchCount(db) == 0 else { return }
    try PendingFindOperations.dismiss(findID, in: db)
    try ArticleMark.find(mark.id).update { $0.findID = #bind(PendingFind.ID?.none) }.execute(db)
  }

  public static func setShown(_ isShown: Bool, pieceID: ContentPiece.ID, in db: Database) throws {
    try ArticleMarkUp.find(pieceID).update { $0.isShown = #bind(isShown) }.execute(db)
  }

  static func encode(_ quotes: [String]) -> String {
    String(decoding: (try? JSONEncoder().encode(quotes)) ?? Data("[]".utf8), as: UTF8.self)
  }
}

extension CockpitMigrations {
  static func registerMarkUp(in migrator: inout DatabaseMigrator) {
    migrator.registerMigration("Mark up articles in place") { db in
      try db.execute(sql: """
        CREATE TABLE articleMarkUps (
          contentPieceID TEXT PRIMARY KEY NOT NULL, markedAt TEXT NOT NULL, promptVersion TEXT NOT NULL,
          model TEXT NOT NULL, cost REAL NOT NULL, partsTotal INTEGER NOT NULL,
          finishedPartsJSON TEXT NOT NULL, sourceKey TEXT NOT NULL, failure TEXT, itemsDropped INTEGER NOT NULL, wasCut INTEGER NOT NULL,
          isShown INTEGER NOT NULL
        ) STRICT;
        CREATE TABLE articleMarks (
          id TEXT PRIMARY KEY NOT NULL, contentPieceID TEXT NOT NULL, position INTEGER NOT NULL,
          name TEXT NOT NULL, kind TEXT NOT NULL, quotesJSON TEXT NOT NULL, detail TEXT, why TEXT,
          linkURL TEXT, decision TEXT NOT NULL
        ) STRICT;
        CREATE INDEX index_articleMarks_on_contentPieceID ON articleMarks(contentPieceID);
        """)
    }
    migrator.registerMigration("Marks remember the Find they kept") { db in
      try db.execute(sql: "ALTER TABLE articleMarks ADD COLUMN findID TEXT")
    }
  }
}
