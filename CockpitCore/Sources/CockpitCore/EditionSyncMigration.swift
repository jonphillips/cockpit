import Foundation
import GRDB
import SQLiteData

extension CockpitMigrations {
  static func registerEditionSync(in migrator: inout DatabaseMigrator) {
    migrator.registerMigration("Preserve Edition chains across devices") { db in
      try db.execute(sql: """
        ALTER TABLE editionEntries ADD COLUMN isFromEssentialStream INTEGER NOT NULL DEFAULT 0;
        ALTER TABLE editionEntries ADD COLUMN resolution TEXT;
        UPDATE editionEntries SET resolution = entryState
          WHERE entryState IN ('dismissed', 'resolved');
        UPDATE editionEntries SET isFromEssentialStream = 1
          WHERE section IN ('essentials', 'essentialBacklog') OR EXISTS (
            SELECT 1 FROM artifacts JOIN streams ON streams.id = artifacts.streamID
            WHERE artifacts.contentPieceID = editionEntries.contentPieceID AND streams.isEssential = 1
          );
        """)
      try EditionResolutionTriggers.install(in: db)
    }
  }
}

enum EditionResolutionTriggers {
  static func install(in db: Database) throws {
    for event in ["INSERT", "UPDATE OF resolution, entryState, timesCarried, firstAdmittedEditionID"] {
      let suffix = event == "INSERT" ? "insert" : "update"
      try db.execute(sql: """
        CREATE TRIGGER edition_resolution_\(suffix) AFTER \(event) ON editionEntries
        BEGIN
          UPDATE editionEntries
          SET entryState = (
            SELECT source.resolution FROM editionEntries AS source
            WHERE source.contentPieceID = editionEntries.contentPieceID
              AND source.firstAdmittedEditionID = editionEntries.firstAdmittedEditionID
              AND source.timesCarried < editionEntries.timesCarried AND source.resolution IS NOT NULL
            ORDER BY source.timesCarried DESC LIMIT 1
          )
          WHERE contentPieceID = new.contentPieceID
            AND firstAdmittedEditionID = new.firstAdmittedEditionID
            AND EXISTS (
              SELECT 1 FROM editionEntries AS source
              WHERE source.contentPieceID = editionEntries.contentPieceID
                AND source.firstAdmittedEditionID = editionEntries.firstAdmittedEditionID
                AND source.timesCarried < editionEntries.timesCarried AND source.resolution IS NOT NULL
                AND source.resolution IS NOT editionEntries.entryState
            )
            AND resolution IS NULL;
          UPDATE editionEntries SET entryState = resolution
            WHERE id = new.id AND resolution IS NOT NULL AND entryState IS NOT resolution;
        END;
        """)
    }
  }
}
