import CockpitCore
import SwiftUI


enum ReaderNoteSheet: Identifiable {
  case list, add(String?), find(String)
  var id: String {
    switch self {
    case .list: "list"
    case .add: "add"
    case .find: "find"
    }
  }
}

extension ReaderView {
  var noteSource: NoteSource {
    readerModel.row.map(NoteSource.init(row:)) ?? NoteSource(contentPieceID: contentPieceID)
  }

  func configureSelectionActions() {
    guard let webView = originalWebViewStore.webView as? EmailSelectionWebView else { return }
    webView.selectionAction = { action, passage in
      switch action {
      case .note: noteSheet = .add(passage)
      case .find: noteSheet = .find(passage)
      case .teach:
        Task {
          if await notesModel.add(passage: passage, words: nil, source: noteSource) {
            teachingPassage = passage
            isShowingTeaching = true
          }
        }
      }
    }
    webView.selectionFailure = { readerModel.errorMessage = $0 }
  }
}
