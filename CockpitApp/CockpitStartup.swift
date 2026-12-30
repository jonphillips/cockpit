import CockpitCore
import Dependencies
import Foundation
import Observation
import SQLiteData
import UIKit

@MainActor
@Observable
final class CockpitStartup {
  static let shared = CockpitStartup()
  private(set) var ready = false
  private(set) var error: String?
  private(set) var syncEnabled = false
  private var startupTask: Task<Void, Never>?
  var deviceName: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }
  @ObservationIgnored @Dependency(\.defaultDatabase) private var database
  @ObservationIgnored @Dependency(\.defaultSyncEngine) private var engine
  @ObservationIgnored @Dependency(\.cockpitSyncEnabled) private var enabled

  func start() async {
    if let startupTask { await startupTask.value; return }
    guard !ready || (syncEnabled && !engine.isRunning) else { return }
    let task = Task { await self.startOnce() }
    startupTask = task
    await task.value
    startupTask = nil
  }

  private func startOnce() async {
    error = nil
    syncEnabled = enabled()
    guard syncEnabled else { ready = true; return }
    do {
      let waiting = try await database.read { try ComposingDeviceOperations.isWaiting(in: $0) }
      let result = await CockpitCloudSync.startIfEnabled()
      if result != .started {
        if waiting { error = String(describing: result) }
        else { ready = true }
        return
      }
      let engine = engine
      try await ComposingDeviceOperations.downloadIfNeeded(in: database) {
        try await engine.fetchChanges()
      }
      try CockpitStorage.applyLaunchClassifications(in: database)
      let name = deviceName
      try await database.write { db in try ComposingDeviceOperations.claimIfIPad(name: name, in: db) }
      ready = true
    } catch {
      self.error = error.localizedDescription
    }
  }

  func prepareForUnattended() async {
    let waiting = (try? await database.read { try ComposingDeviceOperations.isWaiting(in: $0) }) ?? true
    if !waiting { await start() }
  }

  func enableCloud() async {
    CockpitCloudSync.enableOnThisDevice()
    ready = false
    await start()
  }

  func designate() async {
    let name = deviceName
    let date = Date()
    do {
      try await database.write { try ComposingDeviceOperations.designate(name: name, at: date, in: $0) }
    } catch {
      self.error = error.localizedDescription
    }
  }

  func useWithoutCloud() {
    engine.stop()
    CockpitCloudSync.disableOnThisDevice()
    syncEnabled = false
    try? CockpitStorage.applyLaunchClassifications(in: database)
    error = nil
    ready = true
  }
}
