import ChatAccessKit
import Dependencies
import Foundation

/// The per-device switch. `UserDefaults` is thread-safe but not marked `Sendable`.
struct ChatShareSettings: @unchecked Sendable {
  let defaults: UserDefaults

  var isEnabled: Bool {
    get { defaults.bool(forKey: ChatShareModel.enabledKey) }
    nonmutating set { defaults.set(newValue, forKey: ChatShareModel.enabledKey) }
  }

  var exportMayExist: Bool {
    get { defaults.bool(forKey: ChatShareModel.exportMayExistKey) }
    nonmutating set { defaults.set(newValue, forKey: ChatShareModel.exportMayExistKey) }
  }
}

private enum ChatAccessContainerKey: DependencyKey {
  /// Cockpit has no separate development app, so every build shares the one `MCP/` folder.
  static let liveValue = ChatAccessContainerClient.live(
    containerIdentifier: CockpitChatExport.containerIdentifier, isDevelopment: false, appName: "Cockpit")

  static let testValue = ChatAccessContainerClient(
    resolveFolder: { throw Unimplemented() }, resolveAndCreateInbox: { throw Unimplemented() })

  private struct Unimplemented: Error {}
}

extension DependencyValues {
  public var chatAccessContainer: ChatAccessContainerClient {
    get { self[ChatAccessContainerKey.self] }
    set { self[ChatAccessContainerKey.self] = newValue }
  }
}
