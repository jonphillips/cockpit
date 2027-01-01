import CockpitCore
import SwiftUI

struct TodayQuickLookSheet: View {
  @Environment(\.dismiss) private var dismiss
  @Bindable var session: TodayQuickLookSessionModel
  @Bindable var todayModel: TodayModel
  @Bindable var model: TodayReadingQueueModel
  @Bindable var tailModel: EditionModel
  let webViews: TodayQuickLookWebViews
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
      if webViews.displayID == session.currentRow.id {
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
            await didChangeQueue()
            reconcileSession()
          },
          trash: {
            await model.trash(session.currentRow)
            await didChangeQueue()
            reconcileSession()
          },
          showsNextCard: false,
          processFromHere: processFromHereAction
        ),
        dispositionQueue: model.dispositionQueue,
        isReachableStreamPiece: session.currentRow.isFollowedStreamPiece,
        originalWebViewStore: webViews.visible
      )
      // Inside `.id`, so it runs for each email. Outside, an advance would not run it again.
      .onAppear { [id = session.currentRow.id] in webViews.readerAppeared(id) }
      .id(session.currentRow.id)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button("Done") { dismiss() }
        }

        TodayUndoDispositionButton(queueModel: model, didChangeQueue: didChangeQueue)
      }
      }
    }
    .onAppear { webViews.visible.sheetAppeared() }
    .onChange(of: webViews.displayID) { _, id in
      if id != nil { webViews.visible.sheetAppeared() }
    }
    .onChange(of: sectionSnapshots) { _, _ in reconcileSession() }
    .onChange(of: model.rows.map(\.id)) { _, _ in reconcileSession() }
  }

  /// Offered in the Reader's More menu only while the piece is still in the queue.
  private var processFromHereAction: (@MainActor () -> Void)? {
    guard model.rows.contains(where: { $0.id == session.currentRow.id }) else { return nil }
    return {
      processFromHere(session)
      dismiss()
    }
  }

  private func reconcileSession() {
    switch session.reconcile(sections: todayModel.sections, queueRows: model.rows) {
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

@MainActor
func makeEditionReaderContext(
  row: TodayReadingQueueRequest.Row,
  tailModel: EditionModel,
  clearSelection: @escaping @MainActor () -> Void,
  didDismiss: (@MainActor () async -> Void)? = nil
) -> EditionReaderContext? {
  guard row.editionEntryID != nil, let entry = tailModel.entry(for: row.id) else { return nil }
  return EditionReaderContext(
    model: tailModel,
    entryID: entry.id,
    rationale: entry.rationale,
    matchedPersonalKnowledgeClaimID: entry.matchedPersonalKnowledgeClaimID,
    clearSelection: clearSelection,
    didDismiss: didDismiss
  )
}
