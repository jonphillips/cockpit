import CockpitCore
import SwiftUI


enum ReaderNoteSheet: Identifiable {
  case list, add(PageSelection?), find(PageSelection?)
  var id: String {
    switch self {
    case .list: "list"
    case .add: "add"
    case .find: "find"
    }
  }
}

extension ReaderView {
  var noteSource: NoteSource { readerModel.noteSource }

  @ViewBuilder
  var readerFindNotice: some View {
    if let notice = savedFindNotice {
      ReaderFindNoticeView(notice: notice,
        canSendRecipe: readerModel.canSendToYesChefFromReader,
        sendPlace: { sendPlaceModel = notice.makeSendPlace() },
        sendToNewYork: { await sendSavedFindToNewYork() },
        sendToYesChef: { await sendSavedFindToYesChef() },
        dismiss: { savedFindNotice = nil })
        .sheet(item: $sendPlaceModel) { place in
          SendPlaceSheet(model: place) { sendPlaceModel = nil }
        }
    }
  }

  @ViewBuilder
  func selectionNoteEditor(_ selection: PageSelection?) -> some View {
    NoteEditor(title: "Add Note", passage: selection?.text, links: selection?.links ?? [],
      errorMessage: { notesModel.errorMessage }) { words, linkURL in
      await notesModel.add(passage: selection?.text, words: words, source: noteSource, linkURL: linkURL)
    }
  }

  @ViewBuilder
  func selectionFindEditor(_ selection: PageSelection?) -> some View {
    KeepFindEditor(passage: selection?.text, name: selection?.text ?? "", errorMessage: { notesModel.errorMessage },
      links: selection?.links ?? []) { name, kind, linkURL in
      let kept = await notesModel.keepFind(
        name: name, kind: kind, passage: selection?.text, source: noteSource, linkURL: linkURL)
      if kept {
        savedFindNotice = BrowserModel.Confirmation(kept: notesModel.lastKeptFind, passage: selection?.text)
      }
      return kept
    }
  }

  func sendSavedFindToNewYork() async {
    guard let findID = savedFindNotice?.findID else { return }
    await readerModel.sendToNewYorkList(findID)
    if readerModel.errorMessage == nil { savedFindNotice = nil }
  }

  func sendSavedFindToYesChef() async {
    guard let findID = savedFindNotice?.findID else { return }
    let model = PendingFindListModel()
    await model.sendToYesChef(findID)
    if model.errorMessage == nil { savedFindNotice = nil }
    else { readerModel.errorMessage = model.errorMessage }
  }

  func openLink(_ url: URL) {
    if let url = readerModel.openLink(url) { openURL(url) }
  }

  func configureSelectionActions() {
    guard let webView = originalWebViewStore.webView as? EmailSelectionWebView else { return }
    webView.setSelectionActions(owner: contentPieceID) { action, selection in
      switch action {
      case .note: noteSheet = .add(selection)
      case .find: noteSheet = .find(selection)
      case .teach:
        let passage = selection.text
        Task {
          if await notesModel.beginTeaching(passage: passage, source: noteSource) {
            teachingPassage = passage
            isShowingTeaching = true
          } else {
            readerModel.errorMessage = notesModel.errorMessage
          }
        }
      }
    } failure: {
      readerModel.errorMessage = $0
    } openLink: {
      openLink($0)
    }
    webView.setMarkTap(owner: contentPieceID) { index, rect, link in
      readerModel.markTapped(index: index, rect: rect, link: link)
    }
  }

  func clearSelectionActions() {
    (originalWebViewStore.webView as? EmailSelectionWebView)?.clearSelectionActions(owner: contentPieceID)
  }
}

private struct ReaderFindNoticeView: View {
  let notice: BrowserModel.Confirmation
  let canSendRecipe: Bool
  let sendPlace: () -> Void
  let sendToNewYork: () async -> Void
  let sendToYesChef: () async -> Void
  let dismiss: () -> Void
  @State private var isSending = false

  var body: some View {
    HStack(spacing: 12) {
      Text(notice.message)
      Spacer(minLength: 4)
      if notice.findID != nil {
        if notice.findKind?.lowercased() == "recipe", canSendRecipe {
          Button("Send to Yes Chef") { send { await sendToYesChef() } }
            .disabled(isSending)
        } else {
          if notice.sendPlaceOffer.isOffered {
            Button("Send Place…", action: sendPlace)
          }
          if notice.findKind?.lowercased() != "recipe" {
            Button("Send to New York List") { send { await sendToNewYork() } }
              .disabled(isSending)
          }
        }
      }
      Button("Dismiss", action: dismiss)
    }
    .padding()
    .background(.regularMaterial)
  }

  private func send(_ action: @escaping () async -> Void) {
    guard !isSending else { return }
    isSending = true
    Task {
      await action()
      isSending = false
    }
  }
}
