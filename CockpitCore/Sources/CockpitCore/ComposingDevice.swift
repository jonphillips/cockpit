import CloudSyncKit
import Dependencies
import Foundation
import SQLiteData

@Table("composingDevices")
public struct ComposingDevice: Equatable, Identifiable, Sendable {
  @Column(primaryKey: true) public let id: UUID
  public var deviceID: UUID
  public var deviceName: String
  public var designatedAt: Date
}

@Table("deviceStates")
public struct DeviceState: Equatable, Identifiable, Sendable {
  @Column(primaryKey: true) public let id: UUID
  public var deviceID: UUID
  public var firstDownloadAt: Date?
}

private enum CockpitSyncEnabledKey: DependencyKey {
  static let liveValue: @Sendable () -> Bool = {
    !UserDefaults.standard.bool(forKey: CockpitCloudSync.disabledOnDeviceKey)
      && CloudSync.isManuallyEnabled(configuration: CockpitCloudSync.configuration)
  }
  static let testValue: @Sendable () -> Bool = { false }
}

extension DependencyValues {
  public var cockpitSyncEnabled: @Sendable () -> Bool {
    get { self[CockpitSyncEnabledKey.self] }
    set { self[CockpitSyncEnabledKey.self] = newValue }
  }
}

public enum ComposingDeviceOperations {
  public static let singletonID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!

  public static func state(in db: Database) throws -> DeviceState? {
    try DeviceState.find(singletonID).fetchOne(db)
  }

  public static func designation(in db: Database) throws -> ComposingDevice? {
    try ComposingDevice.find(singletonID).fetchOne(db)
  }

  public static func canCompose(in db: Database) throws -> Bool {
    @Dependency(\.cockpitSyncEnabled) var syncEnabled
    guard syncEnabled() else { return true }
    guard let state = try state(in: db), let device = try designation(in: db) else { return false }
    return state.deviceID == device.deviceID
  }

  public static func isWaiting(in db: Database) throws -> Bool {
    @Dependency(\.cockpitSyncEnabled) var syncEnabled
    guard syncEnabled() else { return false }
    return try state(in: db)?.firstDownloadAt == nil
  }

  public static func initialize(deviceID: UUID, in db: Database) throws {
    if try state(in: db) == nil {
      try DeviceState.insert {
        DeviceState.Draft(id: singletonID, deviceID: deviceID, firstDownloadAt: nil)
      }.execute(db)
    }
  }

  public static func downloadIfNeeded(
    in database: any DatabaseWriter, fetch: @Sendable () async throws -> Void,
    isAvailable: @Sendable () async -> Bool = { true },
    now: @Sendable () -> Date = Date.init
  ) async throws {
    guard try await database.read({ try isWaiting(in: $0) }) else { return }
    try await fetch()
    guard await isAvailable() else { throw DownloadError.interrupted }
    let date = now()
    try await database.write { db in
      @Dependency(\.cockpitSyncEnabled) var syncEnabled
      guard syncEnabled() else { throw DownloadError.interrupted }
      try finishDownload(at: date, in: db)
      try CockpitStorage.applyLaunchClassifications(in: db)
    }
  }

  public enum DownloadError: Error { case interrupted }

  public static func clearDownload(in db: Database) throws {
    try DeviceState.find(singletonID).update { $0.firstDownloadAt = #bind(nil as Date?) }.execute(db)
  }

  public static func finishDownload(at date: Date, in db: Database) throws {
    try DeviceState.find(singletonID).update { $0.firstDownloadAt = #bind(date) }.execute(db)
  }

  public static func designate(name: String, at date: Date, in db: Database) throws {
    guard let state = try state(in: db), state.firstDownloadAt != nil else { return }
    try ComposingDevice.upsert {
      ComposingDevice.Draft(id: singletonID, deviceID: state.deviceID, deviceName: name, designatedAt: date)
    }.execute(db)
  }

  public static func claimIfIPad(name: String, in db: Database) throws {
    guard name == "iPad", try designation(in: db) == nil else { return }
    try designate(name: name, at: Date(), in: db)
  }

  public static func permitsPolicy(for pieceID: UUID, in db: Database) throws -> Bool {
    @Dependency(\.cockpitSyncEnabled) var syncEnabled
    guard syncEnabled() else { return true }
    guard try canCompose(in: db), let designation = try designation(in: db) else { return false }
    guard let receivedAt = try GmailArtifactProvenance.latest(forContentPiece: pieceID, in: db)?.receivedAt
    else { return false }
    return receivedAt > designation.designatedAt
  }
}

extension CockpitMigrations {
  static func registerComposingDevice(in migrator: inout DatabaseMigrator) {
    migrator.registerMigration("Add composing device and local download state") { db in
      try db.execute(sql: """
        CREATE TABLE composingDevices (
          id TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE,
          deviceID TEXT NOT NULL, deviceName TEXT NOT NULL, designatedAt TEXT NOT NULL
        ) STRICT;
        CREATE TABLE deviceStates (
          id TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE,
          deviceID TEXT NOT NULL, firstDownloadAt TEXT
        ) STRICT;
        """)
    }
  }
}
