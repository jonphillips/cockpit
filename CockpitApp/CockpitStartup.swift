import CloudKit
import CockpitCore
import CloudSyncKit
import Dependencies
import Foundation
import Observation
import SQLiteData
import UIKit

@MainActor
@Observable
final class CockpitStartup {
  private(set) var ready = false
  private(set) var error: String?
  private(set) var designationName: String?
  private(set) var syncEnabled = false
  private(set) var starting = false
  var deviceName: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }
  @ObservationIgnored @Dependency(\.defaultDatabase) private var database
  @ObservationIgnored @Dependency(\.defaultSyncEngine) private var engine
  @ObservationIgnored @Dependency(\.cockpitSyncEnabled) private var enabled

  func start() async {
    guard !starting else { return }
    starting = true
    defer { starting = false }
    error = nil
    syncEnabled = enabled()
    guard syncEnabled else { ready = true; return }
    do {
      let result = await CockpitCloudSync.startIfEnabled()
      guard result == .started else {
        error = String(describing: result)
        return
      }
      let waiting = try await database.read { try ComposingDeviceOperations.isWaiting(in: $0) }
      if waiting {
        try await engine.fetchChanges()
        let date = Date()
        try await database.write { try ComposingDeviceOperations.finishDownload(at: date, in: $0) }
      }
      let name = deviceName
      try await database.write { db in try ComposingDeviceOperations.claimIfIPad(name: name, in: db) }
      designationName = try await database.read { try ComposingDeviceOperations.designation(in: $0)?.deviceName }
      ready = true
    } catch {
      self.error = error.localizedDescription
    }
  }

  func designate() async {
    let name = deviceName
    let date = Date()
    do {
      try await database.write { try ComposingDeviceOperations.designate(name: name, at: date, in: $0) }
      designationName = try await database.read { try ComposingDeviceOperations.designation(in: $0)?.deviceName }
    } catch {
      self.error = error.localizedDescription
    }
  }

  func useWithoutCloud() {
    engine.stop()
    CockpitCloudSync.disableOnThisDevice()
    syncEnabled = false
    error = nil
    ready = true
  }
}
