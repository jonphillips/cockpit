import CloudKit
import CloudSyncKit
import Dependencies
import Foundation
import SQLiteData

public enum CockpitStorage {
  public static func liveDatabasePath() -> String {
    let directory = URL.applicationSupportDirectory.appending(
      path: "Cockpit", directoryHint: .isDirectory
    )
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory.appending(path: "cockpit.sqlite").path(percentEncoded: false)
  }
}

extension DependencyValues {
  public mutating func bootstrapDatabase() throws {
    @Dependency(\.context) var context
    var configuration = Configuration()
    configuration.prepareDatabase { db in
      db.add(function: SyncEngine.$isSynchronizing)
      try db.attachMetadatabase(containerIdentifier: CockpitCloudSync.configuration.containerIdentifier)
      db.trace(options: .profile) { event in
        guard case let .profile(statement, duration) = event else { return }
        MorningPrepStatementTrace.record(sql: statement.sql, duration: duration)
      }
    }
    let database: any DatabaseWriter = if context == .live {
      try SQLiteData.defaultDatabase(
        path: CockpitStorage.liveDatabasePath(), configuration: configuration
      )
    } else {
      try SQLiteData.defaultDatabase(configuration: configuration)
    }
    try CockpitMigrations.makeMigrator().migrate(database)
    defaultDatabase = database
    defaultSyncEngine = try CockpitCloudSync.makeSyncEngine(for: database)
    try database.write { db in
      try ComposingDeviceOperations.initialize(deviceID: UUID(), in: db)
    }
    // After the SyncEngine installs its change-tracking triggers, so the reclassified treatments
    // reach devices that have no Gmail artifacts to reclassify from.
    try CockpitStorage.applyLaunchClassifications(in: database)
  }
}

extension CockpitStorage {
  public static func applyLaunchClassifications(in database: any DatabaseWriter) throws {
    try database.write { db in
      guard try !ComposingDeviceOperations.isWaiting(in: db) else { return }
      try applyLaunchClassifications(in: db)
    }
  }

  static func applyLaunchClassifications(in db: Database) throws {
    _ = try EmailTreatmentOperations.applyClassifierRevisionIfNeeded(in: db)
    _ = try EmailTreatmentOperations.applyCorrectionsIfNeeded(in: db)
  }
}

enum CockpitMigrations {
  static func makeMigrator() -> DatabaseMigrator {
    var migrator = DatabaseMigrator()
    migrator.registerMigration("Create persistence spine tables") { db in
      try #sql(
        """
        CREATE TABLE "interestAreas" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE,
          "name" TEXT NOT NULL,
          "guidance" TEXT NOT NULL DEFAULT '',
          "sortOrder" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0
        ) STRICT
        """
      ).execute(db)
      try #sql(
        """
        CREATE TABLE "streams" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE,
          "name" TEXT NOT NULL,
          "publisher" TEXT NOT NULL,
          "interestAreaID" TEXT REFERENCES "interestAreas"("id") ON DELETE SET NULL,
          "transport" TEXT NOT NULL,
          "locator" TEXT NOT NULL,
          "handling" TEXT NOT NULL DEFAULT 'following',
          "isEssential" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0,
          "followState" TEXT NOT NULL DEFAULT 'active',
          "autoLibrary" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0
        ) STRICT
        """
      ).execute(db)
      try #sql(
        """
        CREATE TABLE "contentPieces" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE,
          "kind" TEXT NOT NULL,
          "title" TEXT NOT NULL,
          "creator" TEXT,
          "publisher" TEXT NOT NULL,
          "publishedAt" TEXT,
          "canonicalURL" TEXT,
          "summary" TEXT,
          "normalizedText" TEXT,
          "subjects" TEXT,
          "isSubstantivePrimary" INTEGER,
          "createdAt" TEXT NOT NULL
        ) STRICT
        """
      ).execute(db)
      try #sql(
        """
        CREATE TABLE "artifacts" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE,
          "streamID" TEXT REFERENCES "streams"("id") ON DELETE SET NULL,
          "transport" TEXT NOT NULL,
          "providerID" TEXT,
          "canonicalURL" TEXT,
          "acquiredAt" TEXT NOT NULL,
          "payloadRef" TEXT,
          "rawSourceText" TEXT,
          "contentPieceID" TEXT REFERENCES "contentPieces"("id") ON DELETE SET NULL
        ) STRICT
        """
      ).execute(db)
      try #sql("CREATE INDEX \"index_artifacts_on_contentPieceID\" ON \"artifacts\" (\"contentPieceID\")").execute(db)
      try #sql("CREATE INDEX \"index_artifacts_on_streamID\" ON \"artifacts\" (\"streamID\")").execute(db)
    }
    migrator.registerMigration("Deduplicate feed artifacts") { db in
      try #sql(
        """
        DELETE FROM "artifacts"
        WHERE "streamID" IS NOT NULL
          AND "providerID" IS NOT NULL
          AND "id" NOT IN (
            SELECT MIN("id")
            FROM "artifacts"
            WHERE "streamID" IS NOT NULL AND "providerID" IS NOT NULL
            GROUP BY "streamID", "providerID"
          )
        """
      ).execute(db)
      try #sql(
        """
        CREATE UNIQUE INDEX "index_artifacts_on_streamID_providerID"
        ON "artifacts" ("streamID", "providerID")
        WHERE "streamID" IS NOT NULL AND "providerID" IS NOT NULL
        """
      ).execute(db)
      try #sql(
        """
        DELETE FROM "artifacts"
        WHERE "streamID" IS NOT NULL
          AND "providerID" IS NULL
          AND "canonicalURL" IS NOT NULL
          AND "id" NOT IN (
            SELECT MIN("id")
            FROM "artifacts"
            WHERE "streamID" IS NOT NULL
              AND "providerID" IS NULL
              AND "canonicalURL" IS NOT NULL
            GROUP BY "streamID", "canonicalURL"
          )
        """
      ).execute(db)
      try #sql(
        """
        CREATE UNIQUE INDEX "index_artifacts_on_streamID_canonicalURL_without_providerID"
        ON "artifacts" ("streamID", "canonicalURL")
        WHERE "streamID" IS NOT NULL
          AND "providerID" IS NULL
          AND "canonicalURL" IS NOT NULL
        """
      ).execute(db)
    }
    registerDestinations(in: &migrator)
    registerLiveStreams(in: &migrator)
    registerPersonalKnowledge(in: &migrator)
    registerEdition(in: &migrator)
    registerS5(in: &migrator)
    registerReaderTeaching(in: &migrator)
    registerRelevanceChange(in: &migrator)
    registerOfflineAvailability(in: &migrator)
    registerGmailIngest(in: &migrator)
    registerEmailTreatment(in: &migrator)
    registerEmailTreatmentDetails(in: &migrator)
    registerTransactionalTreatment(in: &migrator)
    registerTodayAttention(in: &migrator)
    registerGmailSyncState(in: &migrator)
    registerGmailDispositionLog(in: &migrator)
    registerGmailDispositionAttempts(in: &migrator)
    registerGmailDispositionPolicies(in: &migrator)
    registerGmailSeriesDispositions(in: &migrator)
    registerCurationRouting(in: &migrator)
    registerSenderTreatmentRoutingMigration(in: &migrator)
    registerFindHandoff(in: &migrator)
    registerGmailReadState(in: &migrator)
    registerGmailPromotions(in: &migrator)
    registerDailyLinks(in: &migrator)
    registerEmailTreatmentClassifierRevision(in: &migrator)
    registerListedFeeds(in: &migrator)
    migrator.registerMigration("Index artifacts for screen reads") { db in
      try #sql(
        """
        CREATE INDEX "index_artifacts_for_screen_reads"
        ON "artifacts" (
          "transport", "id", "streamID", "providerID", "canonicalURL", "acquiredAt",
          "providerIsUnread", "contentPieceID", "providerProvenance"
        )
        """
      ).execute(db)
      try #sql(
        """
        CREATE INDEX "index_artifacts_on_streamID_contentPieceID"
        ON "artifacts" ("streamID", "contentPieceID")
        """
      ).execute(db)
    }
    migrator.registerMigration("Index artifacts by provider ID") { db in
      try #sql("CREATE INDEX \"index_artifacts_on_providerID\" ON \"artifacts\" (\"providerID\")").execute(db)
    }
    migrator.registerMigration("Preserve explicit primary material corrections") { db in
      try #sql("""
        ALTER TABLE "contentPieces" ADD COLUMN "isSubstantivePrimaryCorrected"
        INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0
        """).execute(db)
    }
    registerBeforeSync(in: &migrator)
    registerEditionSync(in: &migrator)
    registerComposingDevice(in: &migrator)
    registerBeforeSyncDispatchFour(in: &migrator)
    registerNotes(in: &migrator)
    migrator.registerMigration("One line capture note link") { db in
      try #sql("ALTER TABLE notes ADD COLUMN linkURL TEXT").execute(db)
    }
    registerMarkUp(in: &migrator)
    registerFindChat(in: &migrator)
    return migrator
  }
}
