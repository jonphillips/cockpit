import Foundation
import CloudKit
import CloudSyncKit
import SQLiteData

public final class CockpitSyncDelegate: SyncEngineDelegate {
  private let database: any DatabaseWriter
  public static let previousAccountKey = "CockpitPreviousCloudAccount"

  public init(database: any DatabaseWriter) { self.database = database }

  public func syncEngine(_ syncEngine: SyncEngine, accountChanged changeType: CKSyncEngine.Event.AccountChange.ChangeType) async {
    let defaults = UserDefaults.standard
    switch changeType {
    case let .signOut(previousUser):
      defaults.set(previousUser.recordName, forKey: Self.previousAccountKey)
    case let .signIn(currentUser):
      let previous = defaults.string(forKey: Self.previousAccountKey)
      defaults.removeObject(forKey: Self.previousAccountKey)
      if let previous, previous != currentUser.recordName {
        await disableAfterAccountChange(syncEngine)
      }
    case .switchAccounts:
      defaults.removeObject(forKey: Self.previousAccountKey)
      await disableAfterAccountChange(syncEngine)
    @unknown default:
      break
    }
  }

  private func disableAfterAccountChange(_ engine: SyncEngine) async {
    CockpitCloudSync.disableOnThisDevice()
    engine.stop()
    do {
      try await database.write { db in try ComposingDeviceOperations.clearDownload(in: db) }
      UserDefaults.standard.removeObject(forKey: CockpitCloudSync.resetDownloadKey)
    } catch {
      UserDefaults.standard.set(true, forKey: CockpitCloudSync.resetDownloadKey)
    }
  }
}

public enum CockpitCloudSync {
  public static let resetDownloadKey = "CockpitResetDownloadBeforeSync"
  public static let disabledOnDeviceKey = "CockpitSyncDisabledOnThisDevice"

  public static func enableOnThisDevice() {
    UserDefaults.standard.removeObject(forKey: disabledOnDeviceKey)
    CloudSync.setManuallyEnabled(true, configuration: configuration)
  }

  public static func disableOnThisDevice() {
    UserDefaults.standard.set(true, forKey: disabledOnDeviceKey)
    UserDefaults.standard.set(false, forKey: configuration.enabledDefaultsKey)
  }

  public static let configuration = CloudSyncConfiguration(
    containerIdentifier: "iCloud.com.jonphillips.cockpit",
    enabledDefaultsKey: "CockpitCloudKitSyncEnabled",
    enabledEnvironmentKey: "COCKPIT_CLOUDKIT_SYNC_ENABLED",
    enabledLaunchArgument: "-CockpitCloudKitSyncEnabled"
  )

  /// Constructed **stopped**, per CloudSyncKit: "the app constructs the engine stopped at
  /// bootstrap, then calls `startIfManuallyEnabled` from `init()`." Starting here would push
  /// records to the container on first launch without the gate ever being consulted, and the
  /// CloudKit schema hardens the moment records exist.
  public static func makeSyncEngine(for database: any DatabaseWriter) throws -> SyncEngine {
    try SyncEngine(
      for: database,
      tables: InterestArea.self, Stream.self, SharedContentPiece.self,
        LaterMembership.self, ListedPieceMark.self, LibraryMembership.self, LibraryNormalizedText.self,
        PersonalKnowledgeClaim.self, PersonalKnowledgeTeaching.self, Edition.self, EditionEntry.self,
        PendingFind.self, EmailSenderTreatmentOverride.self, ContentRoleRoutingRule.self,
        GmailDispositionPolicy.self, DailyLink.self, ComposingDevice.self, Note.self,
      containerIdentifier: configuration.containerIdentifier,
      startImmediately: false,
      delegate: CockpitSyncDelegate(database: database)
    )
  }

  /// Call from app `init()`. Starts the engine only when the enablement gate is on and an
  /// iCloud account is available. The gate is off until `-CockpitCloudKitSyncEnabled` is
  /// passed once, which is then persisted so later launches from the Home Screen still sync.
  /// The result is returned rather than discarded so a sync-health row can surface it later.
  @discardableResult
  public static func startIfEnabled() async -> CloudSync.StartResult {
    guard !UserDefaults.standard.bool(forKey: disabledOnDeviceKey) else { return .disabled }
    CloudSync.persistManualEnablementFromLaunchEnvironment(configuration: configuration)
    return await CloudSync.startIfManuallyEnabled(configuration: configuration)
  }
}
