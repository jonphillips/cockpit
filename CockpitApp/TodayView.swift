import CockpitCore
import SwiftUI

struct TodayView: View {
  @Bindable var model: TodayModel
  @Bindable var queueModel: TodayReadingQueueModel
  @Bindable var tailModel: EditionModel
  @Bindable var morningPrep: MorningPrep
  @Bindable var dailyLinkModel: DailyLinkModel
  @Bindable var shellModel: ShellModel
  @Binding var feedSelection: FeedsSelection?
  let didChangeQueue: @MainActor () async -> Void

  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  @State private var quickLookWebViewStore = TodayOriginalWebViewStore()
  @Namespace private var readerTransition
  @State private var isConfirmingTailRecompose = false
  @State private var isShowingRecentTrashes = false
  @State private var quickLookSession: TodayQuickLookSession?
  @State private var quickLookLeaveID: ContentPiece.ID?
  @State private var suppressQuickLookLeave = false
  @State private var offerReviewRole: ContentRole?

  var body: some View {
    NavigationStack {
      TodayLandingView(
        model: model,
        queueModel: queueModel,
        tailModel: tailModel,
        morningPrep: morningPrep,
        dailyLinkModel: dailyLinkModel,
        readerNamespace: readerTransition,
        openFeeds: {
          feedSelection = .all
          shellModel.select(.feeds)
        },
        openSettings: { shellModel.select(.settings) },
        readableContentPieceIDs: readingQueueContentPieceIDs,
        didChangeQueue: didChangeQueue,
        openQuickLook: openQuickLook,
        openOfferReview: { offerReviewRole = $0 }
      )
      .overlay {
        if model.sections.isEmpty && model.offerDoors.isEmpty && model.feedsDoor == nil
          && tailRows.isEmpty && !tailModel.isComposing
        {
          ContentUnavailableView(
            "Nothing to Review", systemImage: "sun.max",
            description: Text("Loose Gmail messages and screened tail stories will appear here."))
        }
      }
      .toolbar { todayToolbar }
    }
    .sheet(isPresented: $isShowingRecentTrashes) {
      RecentTrashSheet(model: model)
    }
    .offerReviewCover(role: $offerReviewRole, model: model) {
      Task { await didChangeQueue() }
    }
    .dispositionAlert(queue: model.dispositionQueue)
    .sheet(item: $quickLookSession, onDismiss: quickLookDismissed) { presentedSession in
      TodayQuickLookSheet(
        session: Binding(
          get: { quickLookSession ?? presentedSession },
          set: { quickLookSession = $0 }
        ),
        todayModel: model,
        model: queueModel,
        tailModel: tailModel,
        originalWebViewStore: quickLookWebViewStore,
        didChangeQueue: didChangeQueue,
        didLeaveRow: { oldID, newID in
          quickLookLeaveID = newID
          Task {
            await queueModel.applySeriesTrashOnQuickLookLeave(oldID)
            await didChangeQueue()
          }
        },
        processFromHere: {
          suppressQuickLookLeave = true
          shellModel.process(from: quickLookSession?.row.id)
        }
      )
      .presentationSizing(.page)
      .presentationDetents([.large])
      .presentationDragIndicator(.visible)
      .navigationTransition(.zoom(sourceID: presentedSession.row.id, in: readerTransition))
    }
    .task {
      try? await dailyLinkModel.$content.load()
      // S-d0b keeps Edition composition behind the standing entry card; opening Today does not
      // spend the editorial budget or silently start a multi-minute judgment pass.
      try? await model.$content.load()
      try? await model.$offers.load()
      await queueModel.reload()
    }
    .onChange(of: morningPrep.records) { _, _ in
      Task { await didChangeQueue() }
    }
    .confirmationDialog(
      "Recompose the tail?", isPresented: $isConfirmingTailRecompose, titleVisibility: .visible
    ) {
      Button("Recompose Tail", role: .destructive) {
        Task {
          await tailModel.recompose()
          await didChangeQueue()
        }
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("This discards today's screened tail and judges its candidates again from scratch.")
    }
    .safeAreaInset(edge: .bottom) { bottomBanner }
  }
}

private extension TodayView {
  @ViewBuilder
  var bottomBanner: some View {
    let batches = model.dispositionQueue.offerReviewBatches
    if !batches.isEmpty || model.errorMessage != nil || queueModel.errorMessage != nil || tailModel.errorMessage != nil
    {
      VStack(spacing: 8) {
        ForEach(batches) { batch in
            TodayDispositionBatchRow(batch: batch, queue: model.dispositionQueue)
        }
        if let error = model.errorMessage ?? queueModel.errorMessage ?? tailModel.errorMessage {
          HStack {
            Text(error)
            Spacer()
            Button("Dismiss") {
              model.errorMessage = nil
              queueModel.errorMessage = nil
              tailModel.errorMessage = nil
            }
          }
        }
      }
      .padding()
      .background(.regularMaterial)
    }
  }

  @ToolbarContentBuilder
  var todayToolbar: some ToolbarContent {
    ToolbarItem(placement: .topBarLeading) {
      if morningPrep.isRunning {
        ProgressView()
          .accessibilityLabel("Refreshing Today")
      } else {
        Button("Refresh", systemImage: "arrow.clockwise") {
          Task { await refreshToday() }
        }
      }
    }

    TodayUndoDispositionButton(queueModel: queueModel, didChangeQueue: didChangeQueue)

    ToolbarItem(placement: .topBarTrailing) {
      Button {
        if queueModel.selectedContentPieceID == nil {
          queueModel.selectedContentPieceID = queueModel.rows.first?.id
        }
        shellModel.process(from: nil)
      } label: {
        Label("Process \(queueModel.rows.count)", systemImage: "list.bullet.rectangle")
      }
      .buttonStyle(.borderedProminent)
    }

    ToolbarItem(placement: .topBarTrailing) {
      Menu {
        Button("Recent Trashes", systemImage: "trash.slash") {
          isShowingRecentTrashes = true
        }
        Divider()
        Button(
          tailModel.edition == nil ? "Compose Tail" : "Recompose Tail",
          systemImage: tailModel.edition == nil ? "sparkles" : "arrow.clockwise"
        ) {
          if tailModel.edition == nil {
            Task {
              await tailModel.composeIfNeeded()
              await didChangeQueue()
            }
          } else {
            isConfirmingTailRecompose = true
          }
        }
        .disabled(tailModel.isComposing)
      } label: {
        Image(systemName: "ellipsis")
      }
      .accessibilityLabel("More Today actions")
    }

    if horizontalSizeClass == .compact && !dailyLinkModel.links.isEmpty {
      ToolbarItem(placement: .topBarTrailing) {
        DailyLinksMenu(model: dailyLinkModel)
      }
    }
  }

  private var tailRows: [CurrentEditionRequest.Row] {
    tailModel.entries.filter {
      ($0.entryState == .admitted || $0.entryState == .seen)
        && readingQueueContentPieceIDs.contains($0.contentPieceID)
    }
  }

  private var readingQueueContentPieceIDs: Set<ContentPiece.ID> {
    Set(queueModel.rows.map(\.id))
  }

  private func refreshToday() async {
    let run = await morningPrep.run(.init(trigger: .manual))
    switch run.mail {
    case let .failed(message): model.errorMessage = message
    case .notAuthorized: model.errorMessage = "Reconnect Gmail to refresh your messages."
    case .outOfTime: model.errorMessage = "Gmail refresh ran out of time. Try again."
    default: model.errorMessage = nil
    }
    await didChangeQueue()
  }

  private func openQuickLook(_ contentPieceID: ContentPiece.ID) {
    guard let row = queueModel.rows.first(where: { $0.id == contentPieceID }) else { return }
    let section = model.sections.first(where: { $0.rows.contains(where: { $0.id == contentPieceID }) })
    suppressQuickLookLeave = false
    quickLookLeaveID = contentPieceID
    quickLookSession = TodayQuickLookSession(
      role: section?.role ?? row.role,
      sectionRowIDs: section?.rows.map(\.id) ?? [contentPieceID],
      row: row
    )
  }

  private func quickLookDismissed() {
    guard !suppressQuickLookLeave, let contentPieceID = quickLookLeaveID else {
      suppressQuickLookLeave = false
      quickLookLeaveID = nil
      return
    }
    quickLookLeaveID = nil
    Task {
      await queueModel.applySeriesTrashOnQuickLookLeave(contentPieceID)
      await didChangeQueue()
    }
  }
}
