import CockpitCore
import UIKit
import WebKit

extension TodayOriginalWebViewStore {
  /// Paints Mark Up's quotes over the loaded page, or clears them. It never edits the page. `decisions` says which
  /// colour each mark takes: undecided, wanted or skipped.
  func paintMarks(_ marks: [[String]], decisions: [String], for id: ContentPiece.ID) async {
    guard finishedPageID == id, currentID == id else { return }
    let source = marks.isEmpty ? MarkUpHighlightScript.clear : MarkUpHighlightScript.paint
    let found = try? await webView.callAsyncJavaScript(
      source, arguments: ["marks": marks, "decisions": decisions], in: nil, contentWorld: .defaultClient)
    (webView as? EmailSelectionWebView)?.hasPaintedMarks = ((found as? Int) ?? 0) > 0
  }

  /// Scrolls the Reader so a painted mark sits near the top.
  func scrollToMark(_ index: Int) async {
    guard let web = webView as? EmailSelectionWebView else { return }
    let result = try? await web.callAsyncJavaScript(
      MarkUpHighlightScript.locate, arguments: ["index": index, "width": web.bounds.width],
      in: nil, contentWorld: .defaultClient)
    guard let y = (result as? [String: Any])?["y"] as? Double else { return }
    var ancestor = web.superview
    while let view = ancestor, !(view is UIScrollView) { ancestor = view.superview }
    guard let outer = ancestor as? UIScrollView else { return }
    let top = web.convert(CGPoint(x: 0, y: y), to: outer).y
    let lowest = outer.contentSize.height - outer.bounds.height + outer.adjustedContentInset.bottom
    let target = max(-outer.adjustedContentInset.top, min(top - 120, lowest))
    outer.setContentOffset(CGPoint(x: outer.contentOffset.x, y: target), animated: true)
  }
}
