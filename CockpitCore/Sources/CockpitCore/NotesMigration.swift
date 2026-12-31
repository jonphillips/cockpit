import GRDB
import SQLiteData

extension CockpitMigrations {
  static func registerNotes(in migrator: inout DatabaseMigrator) {
    migrator.registerMigration("Sync notes and admit their pieces") { db in
      try db.execute(sql: """
        CREATE TABLE notes (
          id TEXT PRIMARY KEY NOT NULL, contentPieceID TEXT, findID TEXT,
          passage TEXT, words TEXT, sourceTitle TEXT, sourcePublisher TEXT, sourceURL TEXT,
          excludesPassageFromExport INTEGER NOT NULL, createdAt TEXT NOT NULL, updatedAt TEXT NOT NULL
        ) STRICT;
        CREATE INDEX index_notes_on_contentPieceID ON notes(contentPieceID);
        """)
      try #sql("""
        CREATE TRIGGER shared_admit_notes AFTER INSERT ON notes
        WHEN NOT \(SyncEngine.$isSynchronizing)
        BEGIN
          INSERT INTO sharedContentPieces
            (contentPieceID, kind, title, creator, publisher, publishedAt, canonicalURL, summary,
             subjects, isSubstantivePrimary, isSubstantivePrimaryCorrected, bodyCompleteness,
             emailTreatment, emailTransactionalKind, createdAt)
          SELECT id, kind, title, creator, publisher, publishedAt, canonicalURL, summary,
             subjects, isSubstantivePrimary, isSubstantivePrimaryCorrected, bodyCompleteness,
             emailTreatment, emailTransactionalKind, createdAt FROM contentPieces
          WHERE id = new.contentPieceID
          ON CONFLICT(contentPieceID) DO NOTHING;
        END;
        """).execute(db)
    }
  }
}
