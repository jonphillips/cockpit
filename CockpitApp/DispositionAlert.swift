import CockpitCore
import SwiftUI

extension View {
  func dispositionAlert(queue: GmailDispositionQueue) -> some View {
    alert(
      queue.alert?.title ?? "",
      isPresented: Binding(
        get: { queue.alert != nil },
        set: { if !$0 { queue.clearAlert() } }
      )
    ) {
      Button("OK") { queue.clearAlert() }
    } message: {
      Text(queue.alert?.message ?? "")
    }
  }
}

enum DispositionBatchMessage {
  static func text(for batch: GmailDispositionQueue.Batch) -> String {
    switch batch.phase {
    case .running:
      let verb = batch.disposition == .trash ? "Trashing" : "Archiving"
      return "\(verb) \(emailCount(batch.contentPieceIDs.count))…"
    case .undoing:
      return "Restoring…"
    case .settled:
      let verb = batch.disposition == .trash ? "Trashed" : "Archived"
      let unconfirmed = batch.unconfirmedIDs.count
      if unconfirmed == 0 { return "\(verb) \(emailCount(batch.applied.count))" }
      let notConfirmed = "Gmail didn't confirm \(emailCount(unconfirmed))"
      return batch.applied.isEmpty
        ? notConfirmed : "\(verb) \(emailCount(batch.applied.count)). \(notConfirmed)."
    }
  }

  static func emailCount(_ count: Int) -> String {
    "\(count) email\(count == 1 ? "" : "s")"
  }
}
