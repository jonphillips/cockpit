import CockpitCore
import SwiftUI

/// Progress, result and Retry for Mark Up. The page stays readable while it runs.
struct MarkUpNotice: View {
  let model: ContentPieceReaderModel

  var body: some View {
    if let notice = model.markUpNotice {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 8) {
          if model.isMarkingUp { ProgressView().controlSize(.small) }
          Label(notice, systemImage: "wand.and.stars")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        if let failure = model.markUpFailureMessage, !model.isMarkingUp {
          HStack {
            Text(failure).font(.caption).foregroundStyle(.secondary)
            Button("Retry") { Task { await model.retryFailedMarkUpParts() } }
              .font(.caption)
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}
