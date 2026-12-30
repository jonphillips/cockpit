import CloudKit
import CockpitCore
import Dependencies
import SQLiteData
import UIKit

@MainActor
enum CockpitStartupWiring {
  static let shared: CockpitStartup = {
    @Dependency(\.defaultDatabase) var database
    @Dependency(\.defaultSyncEngine) var engine
    @Dependency(\.cockpitSyncEnabled) var enabled
    let activeEngine = engine
    let container = CKContainer(identifier: CockpitCloudSync.configuration.containerIdentifier)
    return CockpitStartup(
      deviceName: UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone",
      database: database, enabled: enabled,
      startEngine: { await CockpitCloudSync.startIfEnabled() },
      fetch: { try await activeEngine.fetchChanges() },
      isAvailable: {
        guard activeEngine.isRunning, let status = try? await container.accountStatus() else { return false }
        return status == .available && activeEngine.isRunning
      },
      stopEngine: { activeEngine.stop() },
      enableSync: { CockpitCloudSync.enableOnThisDevice() },
      disableSync: { CockpitCloudSync.disableOnThisDevice() })
  }()
}
