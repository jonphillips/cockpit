import Foundation
import SQLiteData

/// The text Jon shares with a chat, shown before it leaves.
public struct FindChatShare: Equatable, Identifiable, Sendable {
  public let id = UUID()
  public let text: String
  public let count: Int
}

extension PendingFindListModel {
  public var chatAnswers: [PendingFindListRequest.ChatAnswer] { content.chatAnswers }

  /// Hand Off on a selection in the Finds tab. Only Finds Jon kept go; the rest are left out.
  public func handOff(_ ids: [PendingFind.ID]) async {
    errorTitle = "Couldn't Hand Off"
    do {
      let date = now
      let handoff = try await database.write { db in try FindChatOperations.handOff(ids, at: date, in: db) }
      chatShare = FindChatShare(text: handoff.text, count: handoff.references.count)
      errorMessage = nil
    } catch is CancellationError {
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  /// Paste takes the same text the tool stages.
  public func pasteChatResults(_ text: String?) async {
    errorTitle = "Couldn't Read the Answers"
    guard let text, !text.isEmpty else {
      errorMessage = "There's nothing to paste."
      return
    }
    do {
      let date = now
      let results = try FindChatResults.decode(text)
      _ = try await database.write { db in try FindChatOperations.stage(results, at: date, in: db) }
      await load()
      errorMessage = nil
    } catch is CancellationError {
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  /// `stagedAt` is the answer Jon saw: a newer one that replaced it isn't accepted unseen.
  public func acceptChatAnswer(_ findID: PendingFind.ID, stagedAt: Date? = nil) async {
    errorTitle = "Couldn't Accept"
    await settleChatAnswer { db in try FindChatOperations.accept(findID, stagedAt: stagedAt, in: db) }
  }

  public func dismissChatAnswer(_ findID: PendingFind.ID, stagedAt: Date? = nil) async {
    errorTitle = "Couldn't Dismiss"
    await settleChatAnswer { db in try FindChatOperations.dismiss(findID, stagedAt: stagedAt, in: db) }
  }

  private func settleChatAnswer(_ write: @escaping @Sendable (Database) throws -> Void) async {
    do {
      try await database.write { db in try write(db) }
      await load()
      errorMessage = nil
    } catch is CancellationError {
    } catch {
      errorMessage = error.localizedDescription
      await load()
    }
  }
}
