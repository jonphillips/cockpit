import ChatAccessKit
import Dependencies
import Foundation
import Observation
import SQLiteData

extension ChatInboxItemKind {
  /// `stage_find_results` files. They never expire unclaimed: Jon may be away for weeks.
  static let findResults = ChatInboxItemKind(fileExtension: "ckfinds", expiresUnclaimed: false, datesProcessedByClaim: false)
}

private enum FindChatInboxFileClientKey: DependencyKey {
  static let liveValue = ChatInboxFileClient.live
  static let testValue = ChatInboxFileClient(
    read: { _ in throw CocoaError(.fileReadUnknown) }, claim: { _, _, _ in }, maintain: { _, _, _ in })
}

extension DependencyValues {
  var findChatInboxFileClient: ChatInboxFileClient {
    get { self[FindChatInboxFileClientKey.self] }
    set { self[FindChatInboxFileClientKey.self] = newValue }
  }
}

/// Takes what `stage_find_results` left in the iCloud Drive inbox and keeps it for review. Only Jon's
/// Accept changes a Find (jon-platform ADR-0007 D3).
@MainActor
@Observable
public final class FindChatInbox {
  @ObservationIgnored @Dependency(\.chatAccessContainer) private var container
  @ObservationIgnored @Dependency(\.findChatInboxFileClient) private var files
  @ObservationIgnored @Dependency(\.defaultDatabase) private var database
  @ObservationIgnored @Dependency(\.date.now) private var now
  @ObservationIgnored private var watcher: ChatInboxWatcher?
  @ObservationIgnored private var busy: Set<URL> = []
  /// What went wrong, for tests and the log. Only `notice` is worth interrupting Jon with.
  public private(set) var message: String?
  /// Set when an answer was thrown away, which he would otherwise never learn.
  public private(set) var notice: String?

  public init() {}

  isolated deinit { watcher?.stop() }

  /// Watches the inbox until cancelled.
  public func run() async {
    do {
      let folder = try await container.resolveAndCreateInbox()
      let watcher = ChatInboxWatcher(folder: folder)
      self.watcher = watcher
      watcher.start()
      message = nil
      for await snapshots in watcher.snapshots {
        // File names begin with their staging time, so an older answer never replaces a newer one.
        for snapshot in snapshots.sorted(by: { $0.name < $1.name })
        where snapshot.isCurrent && snapshot.url.pathExtension == "ckfinds" {
          await take(snapshot.url, in: folder)
        }
      }
    } catch is CancellationError {
    } catch {
      message = error.localizedDescription
    }
    watcher?.stop()
    watcher = nil
  }

  /// One staged item: kept for review and moved to Processed. An answer for a Find this device never
  /// handed off stays where it is, for the device that did. Text that isn't the contract is cleared.
  func take(_ url: URL, in folder: ChatAccessFolder) async {
    guard busy.insert(url).inserted else { return }
    defer { busy.remove(url) }
    do {
      let text = try await files.read(url)
      let results: FindChatResults
      do {
        results = try FindChatResults.decode(text)
      } catch {
        _ = try await claim(url, in: folder)
        notice = "An answer from a chat wasn't in Cockpit's format, so it was cleared."
        message = notice
        return
      }
      let known = try await database.read { db in try FindChatOperations.handedOffReferences(in: db) }
      // Another device's hand-off stays for that device.
      guard (try? results.validate(known: known)) != nil else { return }
      // Whichever device moves it to Processed first keeps it; the other drops it.
      guard try await claim(url, in: folder) else { return }
      let date = now
      _ = try await database.write { db in try FindChatOperations.stage(results, at: date, in: db) }
    } catch is CancellationError {
    } catch {
      message = error.localizedDescription
    }
  }

  /// Whether this device moved the item to Processed. False when another device already had.
  private func claim(_ url: URL, in folder: ChatAccessFolder) async throws -> Bool {
    do {
      try await files.claim(folder, url, .findResults)
      return true
    } catch where !FileManager.default.fileExists(atPath: url.path) {
      return false
    }
  }
}
