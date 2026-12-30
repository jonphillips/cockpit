import Foundation
import CloudKit
import CloudSyncKit
import SQLiteData

public final class CockpitSyncDelegate: SyncEngineDelegate {
  public init() {}

  public func syncEngine(_ syncEngine: SyncEngine, accountChanged changeType: CKSyncEngine.Event.AccountChange.ChangeType) async {
    switch changeType {
    case .switchAccounts:
      CockpitCloudSync.disableOnThisDevice()
      syncEngine.stop()
    case .signOut, .signIn:
      break
    @unknown default:
      break
    }
  }
}

public enum CockpitCloudSync {
  public static let disabledOnDeviceKey = "CockpitSyncDisabledOnThisDevice"

  public static func restoreExplicitEnablement() {
    let process = ProcessInfo.processInfo
    guard process.arguments.contains(configuration.enabledLaunchArgument)
      || process.environment[configuration.enabledEnvironmentKey] == "1"
      || process.environment[configuration.enabledEnvironmentKey]?.lowercased() == "true" else { return }
    UserDefaults.standard.removeObject(forKey: disabledOnDeviceKey)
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
        GmailDispositionPolicy.self, DailyLink.self, ComposingDevice.self,
      containerIdentifier: configuration.containerIdentifier,
      startImmediately: false,
      delegate: CockpitSyncDelegate()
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
