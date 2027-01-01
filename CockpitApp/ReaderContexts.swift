import CockpitCore
import SwiftUI


struct ReaderReplySheet: Identifiable {
  let id = UUID()
  let model: ReaderReplyModel
}

struct EditionReaderContext {
  let model: EditionModel
  let entryID: EditionEntry.ID
  let rationale: String?
  let matchedPersonalKnowledgeClaimID: PersonalKnowledgeClaim.ID?
  /// The parent list owns split-view selection. Clearing it after a terminal tail action prevents
  /// a regular-width detail column from re-rendering the resolved row as a plain Reader.
  let clearSelection: @MainActor () -> Void
  let didDismiss: (@MainActor () async -> Void)?
}

struct ReaderQueueContext {
  let model: TodayReadingQueueModel
  let row: TodayReadingQueueRequest.Row
  let archive: @MainActor () async -> Void
  let trash: @MainActor () async -> Void
  var showsNextCard = true
  /// Quick look only: opens Process at this piece. Nil elsewhere, so More doesn't offer it.
  var processFromHere: (@MainActor () -> Void)? = nil
}

struct ReaderRationaleView: View {
  let rationale: String
  let matchedClaim: PersonalKnowledgeRequest.Row?
  let correctClaim: (PersonalKnowledgeRequest.Row) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text("Why you're seeing this").font(.caption).foregroundStyle(.secondary)
      Text(rationale)
      if let matchedClaim {
        Button("Correct this understanding", systemImage: "pencil") {
          correctClaim(matchedClaim)
        }
        .font(.caption)
        .accessibilityHint("Correct the Personal Knowledge claim named by this explanation")
      }
    }
    .padding()
    .background(.thinMaterial, in: .rect(cornerRadius: 12))
  }
}
