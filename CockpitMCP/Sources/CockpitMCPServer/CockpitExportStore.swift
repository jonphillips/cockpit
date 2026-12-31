import ChatAccessKit
import CockpitCore
import Foundation

struct ExportSnapshot: Sendable {
  var value: CockpitChatExport
  var ageMinutes: Int
}

struct ReadToolError: LocalizedError {
  var errorDescription: String?
  init(_ text: String) { errorDescription = text }
}

/// The newest export from any device, decoded and version checked.
actor CockpitExportStore {
  private let home: URL
  private let isDevelopment: Bool
  private let now: @Sendable () -> Date
  private let materialize: ChatAccessExportReader.Materializer?
  private let deadline: Duration
  private var reader: ChatAccessExportReader?
  private var cached: (data: Data, value: CockpitChatExport)?

  init(
    home: URL, isDevelopment: Bool, now: @escaping @Sendable () -> Date,
    materialize: ChatAccessExportReader.Materializer?, deadline: Duration
  ) {
    self.home = home
    self.isDevelopment = isDevelopment
    self.now = now
    self.materialize = materialize
    self.deadline = deadline
  }

  func load() async throws -> ExportSnapshot {
    let value = try await latest()
    return ExportSnapshot(value: value, ageMinutes: max(0, Int(now().timeIntervalSince(value.generatedAt) / 60)))
  }

  private func latest() async throws -> CockpitChatExport {
    if reader == nil {
      let folder = try ChatAccessHelperFolder.existing(
        containerIdentifier: CockpitChatExport.containerIdentifier, isDevelopment: isDevelopment, home: home)
      reader = ChatAccessExportReader(folder: folder, materializationDeadline: deadline, materialize: materialize)
    }
    let data: Data
    do {
      data = try await reader!.readLatest().data
    } catch ChatAccessExportReaderError.noExport {
      throw ReadToolError(
        "No Cockpit export yet. On the iPad, turn on Settings → Share with chat assistants.")
    } catch ChatAccessExportReaderError.materializationTimedOut {
      throw ReadToolError("The Cockpit export is still downloading from iCloud. Try again in a minute.")
    }
    if let cached, cached.data == data { return cached.value }
    do {
      let value = try CockpitChatExport.decode(data)
      cached = (data, value)
      return value
    } catch let CockpitChatExport.DecodeError.unsupportedVersion(version) {
      throw ReadToolError(
        version > CockpitChatExport.currentVersion
          ? "This Cockpit export uses a newer format. Reinstall the Cockpit helper."
          : "This Cockpit export uses an older format. Open Cockpit and tap Refresh in Settings.")
    }
  }
}
