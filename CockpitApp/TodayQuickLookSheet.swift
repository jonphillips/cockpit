import CockpitCore
import SwiftUI

struct TodayQuickLookSession: Identifiable {
  let id = UUID()
  let role: ContentRole
  let sectionRowIDs: [ContentPiece.ID]
  var row: TodayReadingQueueRequest.Row
}

struct TodayQuickLookSheet: View {
  @Environment(\.dismiss) private var dismiss
  @Binding var session: TodayQuickLookSession
  @Bindable var todayModel: TodayModel
  @Bindable var model: TodayReadingQueueModel
  @Bindable var tailModel: EditionModel
  let originalWebViewStore: TodayOriginalWebViewStore
  let didChangeQueue: @MainActor () async -> Void
  let didLeaveRow: @MainActor (ContentPiece.ID, ContentPiece.ID?) -> Void
  let processFromHere: @MainActor () -> Void
  @State private var isLeavingCurrentRow = false

  private struct SectionSnapshot: Equatable {
    let role: ContentRole
    let ids: [ContentPiece.ID]
  }

  private var sectionSnapshots: [SectionSnapshot] {
    todayModel.sections.map { SectionSnapshot(role: $0.role, ids: $0.rows.map(\.id)) }
  }

  var body: some View {
    NavigationStack {
      ReaderView(
        contentPieceID: session.row.id,
        editionContext: makeEditionReaderContext(
          row: session.row,
          tailModel: tailModel,
          clearSelection: { dismiss() },
          didDismiss: { await model.recordDismissed(session.row) }
        ),
        queueContext: ReaderQueueContext(
          model: model,
          row: session.row,
          archive: {
            await model.archive(session.row)
            await didChangeQueue()
          },
          trash: {
            await model.trash(session.row)
            await didChangeQueue()
          },
          showsNextCard: false
        ),
        dispositionQueue: model.dispositionQueue,
        isReachableStreamPiece: session.row.isFollowedStreamPiece,
        originalWebViewStore: originalWebViewStore
      )
      .id(session.row.id)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button("Done") { dismiss() }
        }

        if model.rows.contains(where: { $0.id == session.row.id }) {
          ToolbarItem(placement: .topBarTrailing) {
            Button("Process from here", systemImage: "list.bullet.rectangle") {
              processFromHere()
              dismiss()
            }
          }
        }

        TodayUndoDispositionButton(queueModel: model, didChangeQueue: didChangeQueue)
      }
    }
    .onChange(of: sectionSnapshots) { _, _ in reconcileSession() }
    .onChange(of: model.rows.map(\.id)) { _, _ in reconcileSession() }
    .onChange(of: session.row.id) { _, _ in isLeavingCurrentRow = false }
  }

  private func reconcileSession() {
    guard !isLeavingCurrentRow else { return }
    // Tail entries keep the existing Dismiss behavior and never advance through mail sections.
    guard session.row.editionEntryID == nil else { return }
    let currentID = session.row.id
    let sectionIDs = todayModel.sections.first(where: { $0.role == session.role })?.rows.map(\.id) ?? []
    let decision = TodayQuickLookNavigation.decision(
      for: currentID,
      remainsInSection: sectionIDs.contains(currentID),
      originalSection: session.sectionRowIDs,
      stillVisible: Set(sectionIDs)
    )
    switch decision {
    case .stay:
      return
    case .close:
      isLeavingCurrentRow = true
      didLeaveRow(currentID, nil)
      dismiss()
    case let .advance(nextID):
      guard let nextRow = model.rows.first(where: { $0.id == nextID }) else { return }
      isLeavingCurrentRow = true
      didLeaveRow(currentID, nextID)
      session.row = nextRow
    }
  }
}

struct TodayUndoDispositionButton: ToolbarContent {
  @Bindable var queueModel: TodayReadingQueueModel
  let didChangeQueue: @MainActor () async -> Void

  var body: some ToolbarContent {
    if let disposition = queueModel.lastDisposition {
      ToolbarItem(placement: .topBarTrailing) {
        Button("Undo", systemImage: "arrow.uturn.backward") {
          Task {
            await queueModel.undoLastDisposition()
            await didChangeQueue()
          }
        }
        .accessibilityLabel(
          "Undo \(disposition.disposition == .archive ? "archive" : "trash") of \(disposition.title)"
        )
        .disabled(
          queueModel.dispositionQueue.batches.first(where: { $0.id == disposition.batchID })?.phase == .undoing
        )
      }
    }
  }
}

func makeEditionReaderContext(
  row: TodayReadingQueueRequest.Row,
  tailModel: EditionModel,
  clearSelection: @escaping @MainActor () -> Void,
  didDismiss: (@MainActor () async -> Void)? = nil
) -> EditionReaderContext? {
  guard let entryID = row.editionEntryID else { return nil }
  return EditionReaderContext(
    model: tailModel,
    entryID: entryID,
    rationale: row.editionRationale,
    matchedPersonalKnowledgeClaimID: row.matchedPersonalKnowledgeClaimID,
    clearSelection: clearSelection,
    didDismiss: didDismiss
  )
}
