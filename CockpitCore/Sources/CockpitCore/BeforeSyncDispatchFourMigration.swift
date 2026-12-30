import GRDB
import SQLiteData

extension CockpitMigrations {
  static func registerBeforeSyncDispatchFour(in migrator: inout DatabaseMigrator) {
    migrator.registerMigration("Reconcile concurrent corrections and returning mail") { db in
      try db.execute(sql: """
        ALTER TABLE personalKnowledgeClaims ADD COLUMN correctsID TEXT;
        ALTER TABLE todayAttentions ADD COLUMN reason TEXT NOT NULL DEFAULT 'cleared';
        """)
      for event in ["INSERT", "UPDATE OF correctsID, status, supersededByID, createdAt"] {
        let suffix = event == "INSERT" ? "insert" : "update"
        try db.execute(sql: """
          CREATE TRIGGER knowledge_correction_\(suffix) AFTER \(event) ON personalKnowledgeClaims
          BEGIN
            UPDATE personalKnowledgeClaims
            SET status = 'superseded', supersededByID = (
              SELECT winner.id FROM personalKnowledgeClaims AS winner
              WHERE winner.correctsID = personalKnowledgeClaims.correctsID
              ORDER BY winner.createdAt DESC, winner.id DESC LIMIT 1
            )
            WHERE correctsID = coalesce(new.correctsID, new.id) AND status = 'current'
              AND id != (
                SELECT winner.id FROM personalKnowledgeClaims AS winner
                WHERE winner.correctsID = coalesce(new.correctsID, new.id)
                ORDER BY winner.createdAt DESC, winner.id DESC LIMIT 1
              );
            UPDATE personalKnowledgeClaims
            SET supersededByID = (
              SELECT winner.id FROM personalKnowledgeClaims AS winner
              WHERE winner.correctsID = personalKnowledgeClaims.id
              ORDER BY winner.createdAt DESC, winner.id DESC LIMIT 1
            )
            WHERE id = coalesce(new.correctsID, new.id) AND status = 'superseded'
              AND EXISTS (SELECT 1 FROM personalKnowledgeClaims AS winner
                WHERE winner.correctsID = personalKnowledgeClaims.id)
              AND supersededByID IS NOT (
                SELECT winner.id FROM personalKnowledgeClaims AS winner
                WHERE winner.correctsID = personalKnowledgeClaims.id
                ORDER BY winner.createdAt DESC, winner.id DESC LIMIT 1
              );
          END;
          """)
      }
    }
  }
}
