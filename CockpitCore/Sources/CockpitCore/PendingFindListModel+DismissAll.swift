import Foundation
import SQLiteData

extension PendingFindListModel {
  public func dismissAll(_ ids: [PendingFind.ID]) async {
    let displayedIDs = Array(Set(ids))
    guard !displayedIDs.isEmpty else { return }
    do {
      let dismissedIDs = try await database.write { db -> [PendingFind.ID] in
        var dismissed: [PendingFind.ID] = []
        for id in displayedIDs {
          guard let find = try PendingFind.find(id).fetchOne(db), find.state == .pending else { continue }
          try PendingFindOperations.dismiss(id, in: db)
          dismissed.append(id)
        }
        return dismissed
      }
      undoBatch = dismissedIDs.isEmpty ? nil : dismissedIDs
      await load()
    } catch is CancellationError {
    } catch {
      errorTitle = "Couldn't Dismiss Finds"
      errorMessage = error.localizedDescription
    }
  }

  public func undoDismissAll() async {
    guard let batch = undoBatch else { return }
    do {
      try await database.write { db in
        for id in batch {
          guard try PendingFind.find(id).fetchOne(db)?.state == .dismissed else { continue }
          try PendingFindOperations.undismiss(id, in: db)
        }
      }
      undoBatch = nil
      await load()
    } catch is CancellationError {
    } catch {
      errorTitle = "Couldn't Undo Dismissal"
      errorMessage = error.localizedDescription
    }
  }
}
