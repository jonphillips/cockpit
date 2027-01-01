import CockpitCore
import SwiftUI


enum ReaderNoteSheet: Identifiable {
  case list, add(String?), find(String?)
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

  func openLink(_ url: URL) {
    if let url = readerModel.openLink(url) { openURL(url) }
  }

  func configureSelectionActions() {
    guard let webView = originalWebViewStore.webView as? EmailSelectionWebView else { return }
    webView.setSelectionActions(owner: contentPieceID) { action, passage in
      switch action {
      case .note: noteSheet = .add(passage)
      case .find: noteSheet = .find(passage)
      case .teach:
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
  }

  func clearSelectionActions() {
    (originalWebViewStore.webView as? EmailSelectionWebView)?.clearSelectionActions(owner: contentPieceID)
  }
}
