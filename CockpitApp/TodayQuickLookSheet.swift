import CockpitCore
import SwiftUI

struct TodayQuickLookSheet: View {
  @Environment(\.dismiss) private var dismiss
  @Bindable var session: TodayQuickLookSessionModel
  @Bindable var todayModel: TodayModel
  @Bindable var model: TodayReadingQueueModel
  @Bindable var tailModel: EditionModel
  let originalWebViewStore: TodayOriginalWebViewStore
  let didChangeQueue: @MainActor () async -> Void
  let didLeaveRow: @MainActor (ContentPiece.ID) -> Void
  let processFromHere: @MainActor (TodayQuickLookSessionModel) -> Void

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
        contentPieceID: session.currentRow.id,
        editionContext: makeEditionReaderContext(
          row: session.currentRow,
          tailModel: tailModel,
          clearSelection: { dismiss() },
          didDismiss: { await model.recordDismissed(session.currentRow) }
        ),
        queueContext: ReaderQueueContext(
          model: model,
          row: session.currentRow,
          archive: {
            await model.archive(session.currentRow)
            if let batchID = model.lastDisposition?.batchID {
              await model.dispositionQueue.waitForSettlement(batchID)
            }
            await didChangeQueue()
            reconcileSession()
          },
          trash: {
            await model.trash(session.currentRow)
            if let batchID = model.lastDisposition?.batchID {
              await model.dispositionQueue.waitForSettlement(batchID)
            }
            await didChangeQueue()
            reconcileSession()
          },
          showsNextCard: false
        ),
        dispositionQueue: model.dispositionQueue,
        isReachableStreamPiece: session.currentRow.isFollowedStreamPiece,
        originalWebViewStore: originalWebViewStore
      )
      .id(session.currentRow.id)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button("Done") { dismiss() }
        }

        if model.rows.contains(where: { $0.id == session.currentRow.id }) {
          ToolbarItem(placement: .topBarTrailing) {
            Button("Process from here", systemImage: "list.bullet.rectangle") {
              processFromHere(session)
              dismiss()
            }
          }
        }

        TodayUndoDispositionButton(queueModel: model, didChangeQueue: didChangeQueue)
      }
    }
    .onChange(of: sectionSnapshots) { _, _ in reconcileSession() }
    .onChange(of: model.rows.map(\.id)) { _, _ in reconcileSession() }
  }

  private func reconcileSession() {
    let currentID = session.currentRow.id
    let isDispositionPending = model.dispositionQueue.batches.contains { batch in
      batch.contentPieceIDs.contains(currentID) && batch.phase != .settled
    }
    let pendingSectionRowIDs = todayModel.rows(for: session.role).map(\.id)
    switch session.reconcile(
      sections: todayModel.sections,
      queueRows: model.rows,
      currentRowDispositionPending: isDispositionPending,
      pendingSectionRowIDs: pendingSectionRowIDs
    ) {
    case .stay, .waitingForRow:
      return
    case let .close(leavingID):
      if let leavingID { didLeaveRow(leavingID) }
      dismiss()
    case let .advance(leavingID, _):
      if let leavingID { didLeaveRow(leavingID) }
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
