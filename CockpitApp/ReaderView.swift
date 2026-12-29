import CockpitCore
import LazyState
import SwiftUI

struct ReaderView: View {
  let contentPieceID: ContentPiece.ID
  let editionContext: EditionReaderContext?
  let queueContext: ReaderQueueContext?
  let onSourceDisposed: (@MainActor () -> Void)?
  let isReachableStreamPiece: Bool
  @State var originalWebViewStore: TodayOriginalWebViewStore
  @LazyState private var model: ContentPieceReaderModel
  @Environment(\.dismiss) var dismissScreen
  @Environment(\.openURL) var openURL
  @State var correctingClaim: PersonalKnowledgeRequest.Row?
  @State var offlineSheet: OfflineAvailabilitySheet?
  @State var replySheet: ReaderReplySheet?
  @State private var messageInfoSheet: MessageInfo?
  @State var isShowingTeaching = false
  @State private var isConfirmingTransactionalCorrection = false

  var readerModel: ContentPieceReaderModel { model }

  var body: some View {
    @Bindable var model = model
    ScrollView {
      readerDocument
    }
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: {
      originalWebViewStore.reportPageWidth(max(1, $0 - 32))
    }
    .background(Theme.paper)
    .toolbar {
      readerToolbar
    }
    .confirmationDialog(
      "Treat all mail from \(model.currentSenderKey ?? "this sender") as transactional?",
      isPresented: $isConfirmingTransactionalCorrection,
      titleVisibility: .visible
    ) {
      Button("Treat Sender as Transactional") {
        Task { await model.correctSenderAsTransactional() }
      }
      Button("Cancel", role: .cancel) {}
    }
    .background {
      VStack {
        Button("Larger Text") { adjustEmailText(by: 1) }
          .keyboardShortcut("+", modifiers: .command)
          .disabled(!isHTMLReaderBody || !model.isEmailZoomPreferenceLoaded)
        Button("Larger Text") { adjustEmailText(by: 1) }
          .keyboardShortcut("=", modifiers: .command)
          .disabled(!isHTMLReaderBody || !model.isEmailZoomPreferenceLoaded)
        Button("Smaller Text") { adjustEmailText(by: -1) }
          .keyboardShortcut("-", modifiers: .command)
          .disabled(!isHTMLReaderBody || !model.isEmailZoomPreferenceLoaded)
        Button("Fit Text") { model.resetEmailTextSize() }
          .keyboardShortcut("0", modifiers: .command)
          .disabled(!isHTMLReaderBody || !model.isEmailZoomPreferenceLoaded)
      }
      .frame(width: 1, height: 1)
      .opacity(0)
      .accessibilityHidden(true)
    }
    .task { await readerAppeared() }
    .dispositionAlert(queue: model.dispositionQueue)
    .sheet(isPresented: $isShowingTeaching, onDismiss: {
      model.cancelTeaching()
    }) {
      ReaderTeachingView(model: model)
    }
    .sheet(item: $correctingClaim) { claim in
      ReaderPersonalKnowledgeCorrectionView(claim: claim)
    }
    .sheet(item: $offlineSheet) { sheet in
      switch sheet {
      case .until:
        OfflineUntilSheet(model: model)
      }
    }
    .sheet(item: $replySheet) { sheet in
      ReaderReplyView(model: sheet.model, sendAndArchive: sendReplyAndArchive)
    }
    .sheet(item: $messageInfoSheet) { info in
      MessageInfoView(info: info, blockingReport: originalWebViewStore.blockingReport)
    }
    .safeAreaInset(edge: .bottom) {
      if let error = model.errorMessage ?? editionContext?.model.errorMessage {
        HStack {
          Text(error)
          Spacer()
          Button("Dismiss") {
            model.errorMessage = nil
            editionContext?.model.errorMessage = nil
          }
        }
        .padding()
        .background(.regularMaterial)
      }
    }
  }

}

private extension ReaderView {
  var readerToolbar: some ToolbarContent {
    ReaderDispositionToolbar(
      model: model,
      editionContext: editionContext,
      queueContext: queueContext,
      openReply: openReply,
      openMail: openMail,
      openMessageInfo: openMessageInfo,
      requestTransactionalCorrection: { isConfirmingTransactionalCorrection = true },
      openTeaching: { isShowingTeaching = true },
      sendToYesChef: sendReaderFindToYesChef,
      archiveSource: archiveReaderSource,
      trashSource: trashReaderSource,
      isTextEntrySheetPresented: isShowingTeaching || replySheet != nil,
      dismissEdition: dismissEditionButtonTapped,
      saveForLater: saveForLaterButtonTapped,
      addToLibrary: addToLibraryButtonTapped,
      chooseOfflineUntil: { offlineSheet = .until },
      keepOffline: { Task { await model.keepOffline() } },
      releaseOffline: { Task { await model.releaseOffline() } },
      correctClaim: { correctingClaim = $0 },
      emailZoomStep: model.emailZoomAdjustmentStep,
      emailZoom: currentEmailZoom,
      showsEmailTextSize: isHTMLReaderBody && model.isEmailZoomPreferenceLoaded,
      canIncreaseEmailZoom: EmailFitZoom.canIncrease(
        designWidth: originalWebViewStore.designWidth,
        viewportWidth: Double(originalWebViewStore.viewportWidth),
        adjustmentStep: model.emailZoomAdjustmentStep
      ),
      canDecreaseEmailZoom: EmailFitZoom.canDecrease(
        designWidth: originalWebViewStore.designWidth,
        viewportWidth: Double(originalWebViewStore.viewportWidth),
        adjustmentStep: model.emailZoomAdjustmentStep
      ),
      smallerEmailText: { model.smallerEmailText(
        designWidth: originalWebViewStore.designWidth,
        viewportWidth: Double(originalWebViewStore.viewportWidth)
      ) },
      largerEmailText: { model.largerEmailText(
        designWidth: originalWebViewStore.designWidth,
        viewportWidth: Double(originalWebViewStore.viewportWidth)
      ) },
      resetEmailText: model.resetEmailTextSize
    )
  }
}

extension ReaderView {
  init(
    contentPieceID: ContentPiece.ID,
    editionContext: EditionReaderContext? = nil,
    queueContext: ReaderQueueContext? = nil,
    dispositionQueue: GmailDispositionQueue = .shared,
    isReachableStreamPiece: Bool = false,
    onSourceDisposed: (@MainActor () -> Void)? = nil,
    originalWebViewStore: TodayOriginalWebViewStore? = nil
  ) {
    self.contentPieceID = contentPieceID
    self.editionContext = editionContext
    self.queueContext = queueContext
    self.onSourceDisposed = onSourceDisposed
    self.isReachableStreamPiece = isReachableStreamPiece
    _originalWebViewStore = State(initialValue: originalWebViewStore ?? TodayOriginalWebViewStore())
    _model = LazyState {
      ContentPieceReaderModel(
        contentPieceID: contentPieceID,
        matchedPersonalKnowledgeClaimID: editionContext?.matchedPersonalKnowledgeClaimID,
        dispositionQueue: dispositionQueue
      )
    }
  }
}

extension ReaderView {
  func archiveReaderSource() async {
    await disposeSource { await readerModel.archiveSource() }
  }

  func trashReaderSource() async {
    await disposeSource { await readerModel.trashSource() }
  }

  private func disposeSource(_ disposition: () async -> Bool) async {
    if await disposition() { onSourceDisposed?() }
  }
}

private extension ReaderView {
  func openMessageInfo() {
    Task {
      await model.loadMessageInfo()
      messageInfoSheet = model.messageInfo
    }
  }

  func openMail() {
    guard let url = model.mailMessageURL else { return }
    openURL(url) { accepted in
      if !accepted { model.errorMessage = "Couldn't open Mail" }
    }
  }
}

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
