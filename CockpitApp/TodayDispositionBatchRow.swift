import CockpitCore
import SwiftUI

struct TodayDispositionBatchRow: View {
  let batch: GmailDispositionQueue.Batch
  let queue: GmailDispositionQueue

  var body: some View {
    HStack {
      Text(DispositionBatchMessage.text(for: batch))
      Spacer()
      if batch.phase == .running || batch.phase == .settled {
        Button("Undo") { Task { await queue.undo(batch.id) } }
          .fontWeight(.semibold)
      }
      if batch.phase == .settled {
        Button("Dismiss") { queue.dismiss(batch.id) }
      }
    }
  }
}
