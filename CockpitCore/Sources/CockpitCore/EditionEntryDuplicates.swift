import GRDB

enum EditionEntryDuplicates {
  static func install(in db: Database) throws {
    // Legacy IDs are random UUIDs. Prefer the derived UUID when present, then use a
    // stable ordering so devices with legacy entries converge on the same survivor.
    let winner = """
      SELECT id FROM editionEntries
      WHERE editionID = new.editionID AND contentPieceID = new.contentPieceID
      ORDER BY CASE WHEN substr(id, 15, 1) = '5' THEN 0 ELSE 1 END, id LIMIT 1
      """
    for event in ["INSERT", "UPDATE OF resolution, entryState, editionID, contentPieceID"] {
      let suffix = event == "INSERT" ? "insert" : "update"
      try db.execute(sql: """
        CREATE TRIGGER edition_duplicates_\(suffix) AFTER \(event) ON editionEntries
        WHEN (SELECT count(*) FROM editionEntries
          WHERE editionID = new.editionID AND contentPieceID = new.contentPieceID) > 1
        BEGIN
          UPDATE editionEntries SET resolution = (
            SELECT resolution FROM editionEntries
            WHERE editionID = new.editionID AND contentPieceID = new.contentPieceID AND resolution IS NOT NULL
            ORDER BY id LIMIT 1
          )
          WHERE id = (\(winner)) AND resolution IS NULL AND EXISTS (
            SELECT 1 FROM editionEntries
            WHERE editionID = new.editionID AND contentPieceID = new.contentPieceID AND resolution IS NOT NULL
          );
          DELETE FROM editionEntries
          WHERE editionID = new.editionID AND contentPieceID = new.contentPieceID AND id != (\(winner));
        END
        """)
    }
  }
}
