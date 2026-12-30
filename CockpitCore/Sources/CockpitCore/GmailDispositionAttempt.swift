import Foundation
import SQLiteData

@Table("gmailDispositionAttempts")
struct GmailDispositionAttempt: Equatable, Sendable {
  @Column(primaryKey: true) let providerID: String
  let id: UUID
  let operation: GmailDispositionOperation
  let attemptedAt: Date

  func record(at confirmedAt: Date? = nil, in db: Database) throws -> GmailDispositionLogEntry {
    if let existing = try GmailDispositionLogEntry.find(id).fetchOne(db) { return existing }
    return try GmailDispositionOperations.recordApplied(
      id: id, providerID: providerID, operation: operation, at: confirmedAt ?? attemptedAt, in: db)
  }
}

extension CockpitMigrations {
  static func registerGmailDispositionAttempts(in migrator: inout DatabaseMigrator) {
    migrator.registerMigration("Gmail disposition attempts") { db in
      try #sql(
        """
        CREATE TABLE "gmailDispositionAttempts" (
          "providerID" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE,
          "id" TEXT NOT NULL,
          "operation" TEXT NOT NULL,
          "attemptedAt" TEXT NOT NULL
        ) STRICT
        """
      ).execute(db)
    }
  }
}
