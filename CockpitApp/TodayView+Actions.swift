import CockpitCore
import SwiftUI

extension TodayView {
  /// Sized as the Reader will size it. A taller host would leave blank space under a short email,
  /// because a web view never reports a content height below its own.
  var spareHost: some View {
    GeometryReader { geometry in
      let spare = quickLookWebViews.spare
      let pageWidth = quickLookWebViews.visible.pageWidth
      TodayOriginalWebView(webView: spare.webView)
        .frame(
          width: spare.readerWidth(in: pageWidth > 0 ? pageWidth : geometry.size.width),
          height: spare.contentHeight)
        .opacity(0.001)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
  }

  struct PreloadState: Equatable {
    let id: ContentPiece.ID?
    let canLoad: Bool
    let holdForAdvance: Bool
  }

  var preloadState: PreloadState {
    let session = quickLookSession
    let id = TodayQuickLookPreload.candidate(
      todayVisible: shellModel.selection == .today,
      appActive: scenePhase == .active,
      reviewingOffer: offerReviewRole != nil,
      currentID: session?.currentRow.id,
      role: session?.role,
      originalSection: session?.sectionRowIDs ?? [],
      sections: model.sections,
      rows: queueModel.rows)
    return PreloadState(
      id: id,
      canLoad: TodayQuickLookPreload.visiblePageFinished(
        currentID: session?.currentRow.id, displayID: quickLookWebViews.displayID,
        finishedPageID: quickLookWebViews.visible.finishedPageID),
      holdForAdvance: shellModel.selection == .today && scenePhase == .active && offerReviewRole == nil
        && session.map { session in
          !model.sections.contains { $0.role == session.role && $0.rows.contains { $0.id == session.currentRow.id } }
        } == true)
  }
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
        if let name = tailModel.composingDeviceName {
          Text("Your \(name) composes the tail.")
        } else {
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
        }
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

  var tailRows: [CurrentEditionRequest.Row] {
    tailModel.entries.filter {
      ($0.entryState == .admitted || $0.entryState == .seen)
        && readingQueueContentPieceIDs.contains($0.contentPieceID)
    }
  }

  var readingQueueContentPieceIDs: Set<ContentPiece.ID> {
    Set(queueModel.rows.map(\.id))
  }

  func refreshToday() async {
    let run = await morningPrep.run(.init(trigger: .manual))
    switch run.mail {
    case let .failed(message): model.errorMessage = message
    case .notAuthorized: model.errorMessage = "Reconnect Gmail to refresh your messages."
    case .outOfTime: model.errorMessage = "Gmail refresh ran out of time. Try again."
    default: model.errorMessage = nil
    }
    await didChangeQueue()
  }

  func openQuickLook(_ contentPieceID: ContentPiece.ID) {
    guard let row = queueModel.rows.first(where: { $0.id == contentPieceID }) else { return }
    let section = model.sections.first(where: { $0.rows.contains(where: { $0.id == contentPieceID }) })
    let session = TodayQuickLookSessionModel(
      row: row,
      role: section?.role ?? row.role,
      sectionRowIDs: section?.rows.map(\.id) ?? [contentPieceID]
    )
    quickLookWebViews.open(contentPieceID, isTap: true)
    quickLookSessionForDismiss = session
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) { quickLookSession = session }
  }

  func quickLookDismissed() {
    quickLookWebViews.close()
    defer { quickLookWebViews.clearOpened() }
    guard let session = quickLookSessionForDismiss else { return }
    quickLookSessionForDismiss = nil
    guard let contentPieceID = session.close() else { return }
    applyQuickLookLeave(contentPieceID)
  }

  func applyQuickLookLeave(_ contentPieceID: ContentPiece.ID) {
    guard quickLookWebViews.takeLeave(contentPieceID) else { return }
    Task {
      await queueModel.applySeriesTrashOnQuickLookLeave(contentPieceID)
      await didChangeQueue()
    }
  }
}
