import ChatAccessKit
import CryptoKit
import Dependencies
import Foundation
import GRDB
import Observation
import SQLiteData

/// Settings' Share with chat assistants: off by default and per device. While it's on, this device's
/// export is rewritten after changes and on foreground. Turning it off removes it.
@MainActor
@Observable
public final class ChatShareModel {
  public nonisolated static let enabledKey = "chatAssistantSharingEnabled"
  /// Set while this device may have an export in iCloud Drive, so a failed removal is tried again.
  nonisolated static let exportMayExistKey = "chatAssistantExportMayExist"

  private enum Pass: Int {
    case ifChanged, always
  }

  @ObservationIgnored @Dependency(\.defaultDatabase) private var database
  @ObservationIgnored @Dependency(\.continuousClock) private var clock
  @ObservationIgnored @Dependency(\.chatAccessContainer) private var container
  @ObservationIgnored private let settings: ChatShareSettings
  @ObservationIgnored private let writer: ChatAccessExportWriter
  @ObservationIgnored private let refresher: ChatAccessExportRefresh
  @ObservationIgnored private var observation: Task<Void, Never>?
  @ObservationIgnored private var pending: Pass?
  @ObservationIgnored private var isBusy = false
  @ObservationIgnored private var idleWaiters: [CheckedContinuation<Void, Never>] = []
  public private(set) var isEnabled: Bool
  private var removalError: String?

  public init(
    defaults: UserDefaults = .standard,
    backgroundTaskClient: ChatAccessExportBackgroundTaskClient = .live,
    deviceClient: ChatAccessExportDeviceClient = .live
  ) {
    @Dependency(\.defaultDatabase) var database
    @Dependency(\.date) var date
    @Dependency(\.uuid) var uuid
    @Dependency(\.chatAccessContainer) var container
    let settings = ChatShareSettings(defaults: defaults)
    let writer = ChatAccessExportWriter(defaults: defaults, makeUUID: { uuid() })
    self.settings = settings
    self.writer = writer
    isEnabled = settings.isEnabled
    refresher = ChatAccessExportRefresh(
      writer: writer,
      resolveFolder: { try await container.resolveFolder() },
      isEnabled: { settings.isEnabled },
      fingerprintedBuild: Self.build(from: database),
      backgroundTaskClient: backgroundTaskClient,
      deviceClient: deviceClient,
      now: { date.now })
  }

  isolated deinit { observation?.cancel() }

  public var isRefreshing: Bool { refresher.isRefreshing }
  public var lastExportDate: Date? { refresher.lastExport?.date }
  public var lastExportSize: Int? { refresher.lastExport?.size }

  public var errorMessage: String? {
    if let removalError { return removalError }
    guard isEnabled else { return nil }
    return switch refresher.lastOutcome {
    case .couldNotStartBackgroundTask: "Cockpit couldn't start the export. Try Refresh again."
    case .alreadyWriting: "An export is already being written. Try Refresh again."
    case let .failed(error): error.localizedDescription
    case .written, .throttled, .none: nil
    }
  }
}

extension ChatShareModel {
  public func setEnabled(_ value: Bool) async {
    guard value != isEnabled else { return }
    isEnabled = value
    settings.isEnabled = value
    removalError = nil
    if value {
      settings.exportMayExist = true
      startObserving()
      await export(.always)
    } else {
      observation?.cancel()
      observation = nil
      pending = nil
      refresher.cancel()
      await removeExport()
    }
  }

  /// On launch and each return to the app.
  public func foreground() async {
    guard isEnabled else {
      if settings.exportMayExist { await removeExport() }
      return
    }
    startObserving()
    await export(.always)
  }

  /// Writes a change that hasn't been exported yet, under a background task.
  public func background() async {
    await export(.ifChanged)
  }

  public func refresh() async {
    await export(.always)
  }

  /// One write or removal at a time. A write asked for during either runs after it, so no change is
  /// dropped and a removal can't take a newer export with it.
  private func export(_ pass: Pass) async {
    guard isEnabled else { return }
    pending = pending.map { $0.rawValue > pass.rawValue ? $0 : pass } ?? pass
    await writePending()
  }

  private func writePending() async {
    guard !isBusy else { return }
    isBusy = true
    while isEnabled, let next = pending {
      pending = nil
      switch next {
      case .ifChanged: await refresher.appDidEnterBackground()
      case .always: await refresher.refresh()
      }
    }
    finishWork()
  }

  private func finishWork() {
    isBusy = false
    let waiters = idleWaiters
    idleWaiters = []
    for waiter in waiters { waiter.resume() }
  }

  private func startObserving() {
    guard observation == nil else { return }
    let changes = ValueObservation.tracking(
      regions: ["notes", "pendingFinds", "personalKnowledgeClaims", "contentPieces", "artifacts", "findChatHandoffs"]
        .map { GRDB.Table($0) },
      fetch: { _ in true }
    )
    .values(in: database, bufferingPolicy: .bufferingNewest(1))
    let clock = clock
    observation = Task { [weak self] in
      do {
        for try await _ in changes {
          // A sync or an ingest commits many times over; wait for it to settle.
          try await clock.sleep(for: .seconds(2))
          await self?.export(.ifChanged)
        }
      } catch {}
    }
  }

  private func removeExport() async {
    // A write already under way would otherwise put the file back.
    while isBusy { await withCheckedContinuation { idleWaiters.append($0) } }
    isBusy = true
    await deleteExport()
    finishWork()
    // Sharing may have been turned back on meanwhile.
    await writePending()
  }

  private func deleteExport() async {
    do {
      let folder = try await container.resolveFolder()
      guard !isEnabled else { return }
      try await Self.delete(folder.exportsURL.appending(path: "\(writer.installationID).json"))
      guard !isEnabled else { return }
      settings.exportMayExist = false
      removalError = nil
    } catch {
      removalError = "Couldn't remove this device's export: \(error.localizedDescription)"
    }
  }

  private nonisolated static func delete(_ url: URL) async throws {
    try await Task.detached(priority: .utility) {
      guard FileManager.default.fileExists(atPath: url.path) else { return }
      var coordinationError: NSError?
      var removalError: Error?
      NSFileCoordinator(filePresenter: nil).coordinate(
        writingItemAt: url, options: .forDeleting, error: &coordinationError
      ) { url in
        do { try FileManager.default.removeItem(at: url) } catch { removalError = error }
      }
      if let error = coordinationError ?? removalError { throw error }
    }.value
  }

  private nonisolated static func build(
    from database: any DatabaseReader
  ) -> ChatAccessExportRefresh.FingerprintedBuild {
    { generatedAt, device, checkCancellation in
      var export = try await database.read { db in
        try ChatExportBuilder.build(in: db, generatedAt: generatedAt, device: device)
      }
      try checkCancellation()
      let data = try export.encoded()
      // The time and device change on every build, so the fingerprint leaves them out.
      export.generatedAt = .distantPast
      export.device = ""
      let digest = SHA256.hash(data: try export.encoded())
      return .init(data: data, fingerprint: digest.map { String(format: "%02x", $0) }.joined())
    }
  }
}
