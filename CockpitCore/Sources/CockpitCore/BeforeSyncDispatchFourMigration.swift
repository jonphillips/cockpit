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
          WHEN new.correctsID IS NOT NULL
          BEGIN
            UPDATE personalKnowledgeClaims
            SET status = 'superseded', supersededByID = (
              SELECT winner.id FROM personalKnowledgeClaims AS winner
              WHERE winner.correctsID = personalKnowledgeClaims.correctsID
              ORDER BY winner.createdAt DESC, winner.id DESC LIMIT 1
            )
            WHERE correctsID = new.correctsID AND status = 'current'
              AND id != (
                SELECT winner.id FROM personalKnowledgeClaims AS winner
                WHERE winner.correctsID = new.correctsID
                ORDER BY winner.createdAt DESC, winner.id DESC LIMIT 1
              );
          END;
          """)
      }
    }
  }
}
