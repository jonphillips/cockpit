import Foundation
import SQLiteData

@Table("sharedContentPieces")
public struct SharedContentPiece: Equatable, Identifiable, Sendable {
  @Column(primaryKey: true) public let contentPieceID: UUID
  public var kind: ContentKind
  public var title: String
  public var creator: String?
  public var publisher: String
  public var publishedAt: Date?
  public var canonicalURL: String?
  public var summary: String?
  public var subjects: String?
  public var isSubstantivePrimary: Bool?
  public var isSubstantivePrimaryCorrected: Bool
  public var bodyCompleteness: BodyCompleteness?
  public var emailTreatment: EmailTreatment?
  public var emailTransactionalKind: EmailTransactionalKind?
  public var createdAt: Date
  public var id: UUID { contentPieceID }
}

enum SharedContentPieceTriggers {
  private static let columns = [
    "kind", "title", "creator", "publisher", "publishedAt", "canonicalURL", "summary", "subjects",
    "isSubstantivePrimary", "isSubstantivePrimaryCorrected", "bodyCompleteness", "emailTreatment",
    "emailTransactionalKind", "createdAt",
  ]

  static func install(in db: Database) throws {
    db.add(function: SyncEngine.$isSynchronizing)
    let names = columns.map { "\"\($0)\"" }.joined(separator: ", ")
    let local = columns.map { "contentPieces.\"\($0)\"" }.joined(separator: ", ")
    for table in ["laterMemberships", "libraryMemberships", "editionEntries", "pendingFinds", "personalKnowledgeTeachings"] {
      try #sql("""
        CREATE TRIGGER \(quote: "shared_admit_" + table, delimiter: .identifier)
        AFTER INSERT ON \(quote: table, delimiter: .identifier)
        WHEN NOT \(SyncEngine.$isSynchronizing)
        BEGIN
          INSERT INTO sharedContentPieces (contentPieceID, \(raw: names))
          SELECT contentPieces.id, \(raw: local) FROM contentPieces
          WHERE contentPieces.id = new.contentPieceID
          ON CONFLICT(contentPieceID) DO NOTHING;
        END
        """).execute(db)
    }
    let assignments = columns.map { "\"\($0)\" = new.\"\($0)\"" }.joined(separator: ", ")
    let changed = columns.map { "\"\($0)\" IS NOT new.\"\($0)\"" }.joined(separator: " OR ")
    try #sql("""
      CREATE TRIGGER shared_local_update AFTER UPDATE ON contentPieces
      WHEN NOT \(SyncEngine.$isSynchronizing)
      BEGIN
        UPDATE sharedContentPieces SET \(raw: assignments)
        WHERE contentPieceID = new.id AND (\(raw: changed));
      END
      """).execute(db)
    let gmail = "EXISTS (SELECT 1 FROM artifacts WHERE contentPieceID = new.contentPieceID AND transport = 'gmail')"
    let value = columns.map { column -> String in
      switch column {
      case "isSubstantivePrimary", "isSubstantivePrimaryCorrected":
        return "CASE WHEN (contentPieces.isSubstantivePrimaryCorrected AND NOT new.isSubstantivePrimaryCorrected) OR new.\"\(column)\" IS NULL THEN contentPieces.\"\(column)\" ELSE new.\"\(column)\" END"
      case "summary", "subjects", "bodyCompleteness":
        let blank = ["summary", "subjects"].contains(column) ? " OR new.\(column) = ''" : ""
        let emptyArray = column == "subjects" ? " OR new.subjects = '[]'" : ""
        return "CASE WHEN new.\"\(column)\" IS NULL\(blank)\(emptyArray) THEN contentPieces.\"\(column)\" ELSE new.\"\(column)\" END"
      case "emailTreatment", "emailTransactionalKind":
        return "CASE WHEN \(gmail) THEN contentPieces.\"\(column)\" ELSE new.\"\(column)\" END"
      default: return "new.\"\(column)\""
      }
    }
    let updates = zip(columns, value).map { "\"\($0.0)\" = \($0.1)" }.joined(separator: ", ")
    for event in ["INSERT", "UPDATE"] {
      try #sql("""
        CREATE TRIGGER \(quote: "shared_receive_" + event, delimiter: .identifier)
        AFTER \(raw: event) ON sharedContentPieces
        WHEN \(SyncEngine.$isSynchronizing)
        BEGIN
          INSERT INTO contentPieces (id, \(raw: names))
          SELECT new.contentPieceID, \(raw: columns.map { "new.\"\($0)\"" }.joined(separator: ", "))
          WHERE NOT EXISTS (SELECT 1 FROM contentPieces WHERE id = new.contentPieceID);
          UPDATE contentPieces SET \(raw: updates) WHERE id = new.contentPieceID;
        END
        """).execute(db)
    }
  }
}
