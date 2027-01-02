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
  @LazyState private var notes: NotesModel
  @Environment(\.dismiss) var dismissScreen
  @Environment(\.openURL) var openURL
  @Environment(\.suppressesReaderShortcuts) private var suppressesReaderShortcuts
  @State var correctingClaim: PersonalKnowledgeRequest.Row?
  @State var offlineSheet: OfflineAvailabilitySheet?
  @State var replySheet: ReaderReplySheet?
  @State private var messageInfoSheet: MessageInfo?
  @State var isShowingTeaching = false
  @State var noteSheet: ReaderNoteSheet?
  @State var savedFindNotice: BrowserModel.Confirmation?
  @State var sendPlaceModel: SendPlaceModel?
  @State var teachingPassage: String?
  @State private var isConfirmingTransactionalCorrection = false

  var readerModel: ContentPieceReaderModel { model }
  var notesModel: NotesModel { notes }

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
    .onAppear { configureSelectionActions() }
    .onDisappear { clearSelectionActions() }
    .task { await readerAppeared() }
    .task(id: readerModel.markUpRevision) { await readerModel.loadMarkUp() }
    .task(id: readerModel.row?.keptPage) { await readerModel.prepareKeptPage() }
    .task { await notesModel.searchChanged() }
    .safeAreaInset(edge: .bottom) { readerFindNotice }
    .sheet(item: $noteSheet) { sheet in
      switch sheet {
      case .list:
        NavigationStack {
          NotesListView(model: notesModel, source: noteSource) { noteSheet = nil }
        }
      case let .add(selection):
        selectionNoteEditor(selection)
      case let .find(selection):
        selectionFindEditor(selection)
      }
    }
    .dispositionAlert(queue: model.dispositionQueue)
    // A cover, not a move: the piece stays selected, so nothing that waits for Jon to leave it runs.
    .fullScreenCover(item: $model.browser) { BrowserView(model: $0) }
    .sheet(isPresented: $isShowingTeaching, onDismiss: {
      model.cancelTeaching()
    }) {
      ReaderTeachingView(model: model, passage: teachingPassage)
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
      openTeaching: { teachingPassage = nil; isShowingTeaching = true },
      openNotes: { noteSheet = .list },
      addNote: { noteSheet = .add(nil) },
      keepAsFind: { noteSheet = .find(nil) },
      noteCount: notesModel.content.totalCount,
      offersHighlighting: isHTMLReaderBody,
      openWeb: { openLink($0) },
      sendToYesChef: sendReaderFindToYesChef,
      archiveSource: archiveReaderSource,
      trashSource: trashReaderSource,
      isTextEntrySheetPresented: isShowingTeaching || replySheet != nil || noteSheet != nil
        || correctingClaim != nil || model.browser != nil || suppressesReaderShortcuts,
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
    _notes = LazyState { NotesModel(pieceID: contentPieceID) }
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
