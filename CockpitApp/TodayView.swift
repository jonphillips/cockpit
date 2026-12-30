import CockpitCore
import SwiftUI
import SQLiteData
import UIKit

struct TodayView: View {
  @Bindable var model: TodayModel
  @Bindable var queueModel: TodayReadingQueueModel
  @Bindable var tailModel: EditionModel
  @Bindable var morningPrep: MorningPrep
  @Bindable var dailyLinkModel: DailyLinkModel
  @Bindable var shellModel: ShellModel
  @Binding var feedSelection: FeedsSelection?
  let didChangeQueue: @MainActor () async -> Void

  @FetchOne(ComposingDevice.all) var designation: ComposingDevice?
  /// Replaces the compose buttons on a device that doesn't compose. The designation is read first, so
  /// the view follows a switch made on either device.
  var composingNote: String? {
    let name = designation?.deviceName
    guard !tailModel.composesHere else { return nil }
    return name.map { "Your \($0) composes the tail." } ?? "Choose which device composes in Settings."
  }

  @Environment(\.horizontalSizeClass) var horizontalSizeClass
  @Environment(\.scenePhase) var scenePhase
  @State var quickLookWebViews = TodayQuickLookWebViews()
  @State var isConfirmingTailRecompose = false
  @State var isShowingRecentTrashes = false
  @State var quickLookSession: TodayQuickLookSessionModel?
  @State var quickLookSessionForDismiss: TodayQuickLookSessionModel?
  @State var offerReviewRole: ContentRole?

  var body: some View {
    NavigationStack {
      TodayLandingView(
        model: model,
        queueModel: queueModel,
        tailModel: tailModel,
        morningPrep: morningPrep,
        dailyLinkModel: dailyLinkModel,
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
    .background { spareHost }
    .sheet(isPresented: $isShowingRecentTrashes) {
      RecentTrashSheet(model: model)
    }
    .offerReviewCover(role: $offerReviewRole, model: model) {
      Task { await didChangeQueue() }
    }
    .dispositionAlert(queue: model.dispositionQueue)
    .sheet(item: $quickLookSession, onDismiss: quickLookDismissed) { presentedSession in
      TodayQuickLookSheet(
        session: presentedSession,
        todayModel: model,
        model: queueModel,
        tailModel: tailModel,
        webViews: quickLookWebViews,
        didChangeQueue: didChangeQueue,
        didLeaveRow: { contentPieceID in
          applyQuickLookLeave(contentPieceID)
        },
        processFromHere: { session in
          _ = session.close(suppressingLeave: true)
          shellModel.process(from: session.currentRow.id)
        }
      )
      .presentationSizing(.page)
      .presentationDetents([.large])
      .presentationDragIndicator(.visible)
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
    .onChange(of: quickLookSession?.currentRow.id) { _, id in
      if let id, quickLookWebViews.displayID != id, !quickLookWebViews.isOpening(id) {
        quickLookWebViews.open(id, isTap: false)
      }
    }
    .onChange(of: preloadState, initial: true) { _, state in
      if state.holdForAdvance { return }
      quickLookWebViews.updateCandidate(state.id, visiblePageFinished: state.canLoad)
    }
    .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
      quickLookWebViews.discardSpare()
    }
    .onChange(of: scenePhase) { _, phase in
      if phase != .active { quickLookWebViews.discardSpare() }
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
      Text("This judges today's candidates again from scratch. Today's tail stays until the new one is ready.")
    }
    .safeAreaInset(edge: .bottom) { bottomBanner }
  }
}

