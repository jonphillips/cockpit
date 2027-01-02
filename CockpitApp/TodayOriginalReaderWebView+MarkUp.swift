import CockpitCore
import WebKit

extension TodayOriginalWebViewStore {
  /// Paints Mark Up's quotes over the loaded page, or clears them. It never edits the page.
  func paintMarks(_ quotes: [String], for id: ContentPiece.ID) async {
    guard finishedPageID == id, currentID == id else { return }
    let source = quotes.isEmpty ? MarkUpHighlightScript.clear : MarkUpHighlightScript.paint
    _ = try? await webView.callAsyncJavaScript(
      source, arguments: ["quotes": quotes], in: nil, contentWorld: .defaultClient)
  }
}
