import GRDB
import Foundation
import SQLiteData

extension CockpitMigrations {
  static func registerBeforeSync(in migrator: inout DatabaseMigrator) {
    migrator.registerMigration("Share only retained pieces and explicit settings") { db in
      try db.execute(sql: """
        CREATE TABLE sharedContentPieces (
          contentPieceID TEXT PRIMARY KEY NOT NULL,
          kind TEXT NOT NULL, title TEXT NOT NULL, creator TEXT, publisher TEXT NOT NULL,
          publishedAt TEXT, canonicalURL TEXT, summary TEXT, subjects TEXT,
          isSubstantivePrimary INTEGER, isSubstantivePrimaryCorrected INTEGER NOT NULL,
          bodyCompleteness TEXT, emailTreatment TEXT, emailTransactionalKind TEXT, createdAt TEXT NOT NULL
        ) STRICT;
        INSERT INTO sharedContentPieces
        SELECT id, kind, title, creator, publisher, publishedAt, canonicalURL, summary, subjects,
          isSubstantivePrimary, isSubstantivePrimaryCorrected, bodyCompleteness,
          emailTreatment, emailTransactionalKind, createdAt FROM contentPieces
        WHERE id IN (
          SELECT contentPieceID FROM laterMemberships UNION SELECT contentPieceID FROM libraryMemberships
          UNION SELECT contentPieceID FROM editionEntries UNION SELECT contentPieceID FROM pendingFinds
          UNION SELECT contentPieceID FROM personalKnowledgeTeachings
        );
        """)
      for (table, key, schema, columns) in [
        ("emailSenderTreatmentOverrides", "senderKey", "senderKey TEXT NOT NULL, treatment TEXT NOT NULL", ["senderKey", "treatment"]),
        ("contentRoleRoutingRules", "locator", "locator TEXT NOT NULL, role TEXT NOT NULL, isFollowed INTEGER NOT NULL, isMuted INTEGER NOT NULL", ["locator", "role", "isFollowed", "isMuted"]),
        ("gmailDispositionPolicies", "kind", "kind TEXT NOT NULL, establishedAt TEXT NOT NULL, enabled INTEGER NOT NULL", ["kind", "establishedAt", "enabled"]),
      ] {
        try db.execute(sql: "ALTER TABLE \(table) RENAME TO old_\(table); CREATE TABLE \(table) (id TEXT PRIMARY KEY NOT NULL, \(schema)) STRICT")
        for row in try Row.fetchAll(db, sql: "SELECT * FROM old_\(table)") {
          let value: String = row[key]
          let id = SettingIdentity.id(table, value)
          let values: [DatabaseValue] = [id.uuidString.lowercased().databaseValue] + columns.map { row[$0] }
          let placeholders = Array(repeating: "?", count: values.count).joined(separator: ",")
          try db.execute(
            sql: "INSERT INTO \(table) (id,\(columns.joined(separator: ","))) VALUES (\(placeholders))",
            arguments: StatementArguments(values))
        }
        try db.execute(sql: "DROP TABLE old_\(table)")
      }
      try db.execute(sql: """
        ALTER TABLE emailTreatmentClassifierState ADD COLUMN correctionsFingerprint TEXT;
        CREATE TABLE listedPieceMarks (
          id TEXT PRIMARY KEY NOT NULL, contentPieceID TEXT NOT NULL, mark TEXT NOT NULL, markedAt TEXT
        ) STRICT;
        """)
      for row in try Row.fetchAll(db, sql: "SELECT * FROM listedPieceStates") {
        let piece: String = row["contentPieceID"]
        guard let uuid = UUID(uuidString: piece) else { continue }
        for (mark, column) in [("opened", "openedAt"), ("dismissed", "dismissedAt")] {
          let date: String? = row[column]
          if let date {
            let id = ListedPieceMark.id(for: uuid, mark: ListedMark(rawValue: mark)!)
            try db.execute(sql: "INSERT INTO listedPieceMarks VALUES (?, ?, ?, ?)",
              arguments: [id.uuidString.lowercased(), uuid.uuidString.lowercased(), mark, date])
          }
        }
      }
      try db.execute(sql: "DROP TABLE listedPieceStates")
      try SharedContentPieceTriggers.install(in: db)
    }
  }
}
