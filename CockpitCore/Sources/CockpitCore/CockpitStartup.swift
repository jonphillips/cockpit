import CloudSyncKit
import Foundation
import Observation
import SQLiteData

@MainActor
@Observable
public final class CockpitStartup {
  public private(set) var ready = false
  public private(set) var error: String?
  public private(set) var syncEnabled = false
  public let deviceName: String

  private let database: any DatabaseWriter
  private let enabled: @Sendable () -> Bool
  private let startEngine: @Sendable () async -> CloudSync.StartResult
  private let fetch: @Sendable () async throws -> Void
  private let isAvailable: @Sendable () async -> Bool
  private let stopEngine: @Sendable () -> Void
  private let enableSync: @Sendable () -> Void
  private let disableSync: @Sendable () -> Void
  private var downloadTask: Task<Void, Never>?
  private var engineTask: Task<Void, Never>?

  public init(
    deviceName: String, database: any DatabaseWriter,
    enabled: @escaping @Sendable () -> Bool,
    startEngine: @escaping @Sendable () async -> CloudSync.StartResult,
    fetch: @escaping @Sendable () async throws -> Void,
    isAvailable: @escaping @Sendable () async -> Bool,
    stopEngine: @escaping @Sendable () -> Void,
    enableSync: @escaping @Sendable () -> Void,
    disableSync: @escaping @Sendable () -> Void
  ) {
    self.deviceName = deviceName
    self.database = database
    self.enabled = enabled
    self.startEngine = startEngine
    self.fetch = fetch
    self.isAvailable = isAvailable
    self.stopEngine = stopEngine
    self.enableSync = enableSync
    self.disableSync = disableSync
  }

  public func start() async {
    syncEnabled = enabled()
    guard syncEnabled else { ready = true; return }
    do {
      if UserDefaults.standard.bool(forKey: CockpitCloudSync.resetDownloadKey) {
        try await database.write { try ComposingDeviceOperations.clearDownload(in: $0) }
        UserDefaults.standard.removeObject(forKey: CockpitCloudSync.resetDownloadKey)
      }
      let waiting = try await database.read { try ComposingDeviceOperations.isWaiting(in: $0) }
      if !waiting {
        ready = true
        resumeEngine()
        return
      }
      if let downloadTask { await downloadTask.value; return }
      let task = Task { await self.finishStartup() }
      downloadTask = task
      await task.value
      downloadTask = nil
    } catch {
      self.error = "iCloud isn't available right now."
    }
  }

  /// Launch work without delaying the foreground or a background preparation run.
  public func resume() {
    Task { await start() }
  }

  private func resumeEngine() {
    guard engineTask == nil else { return }
    engineTask = Task {
      await finishStartup()
      engineTask = nil
    }
  }

  private func finishStartup() async {
    error = nil
    let result = await startEngine()
    guard enabled() else { openWithoutCloud(); return }
    guard result == .started else {
      if !ready {
        if result == .unavailable("noAccount") {
          error = "Sign in to iCloud in Settings, then try again."
        } else {
          error = "iCloud isn't available right now."
        }
      }
      return
    }
    do {
      try await ComposingDeviceOperations.downloadIfNeeded(
        in: database, fetch: fetch, isAvailable: isAvailable)
      guard enabled() else { openWithoutCloud(); return }
      let name = deviceName
      try await database.write { try ComposingDeviceOperations.claimIfIPad(name: name, in: $0) }
      ready = true
    } catch {
      guard enabled() else { openWithoutCloud(); return }
      if !ready { self.error = "iCloud isn't available right now." }
    }
  }

  /// Sync is off, by Jon's choice or because the account changed while starting. Nothing is left to
  /// wait for, so the app opens on its local data.
  private func openWithoutCloud() {
    syncEnabled = false
    try? CockpitStorage.applyLaunchClassifications(in: database)
    error = nil
    ready = true
  }

  public func enableCloud() async {
    enableSync()
    ready = false
    await start()
  }

  public func designate() async {
    let name = deviceName
    let date = Date()
    do {
      try await database.write { try ComposingDeviceOperations.designate(name: name, at: date, in: $0) }
    } catch {
      self.error = error.localizedDescription
    }
  }

  public func useWithoutCloud() {
    stopEngine()
    disableSync()
    openWithoutCloud()
  }
}
