import CockpitCore
import UIKit
import WebKit

enum ReaderSelectionAction {
  case note, find, teach
}

/// Uses WebKit's selection without enabling the email's content scripts or changing its markup.
@MainActor
final class EmailSelectionWebView: WKWebView {
  private var selectionOwner: UUID?
  private var selectionAction: ((ReaderSelectionAction, PageSelection) -> Void)?
  private var selectionFailure: ((String) -> Void)?
  private var linkAction: ((URL) -> Void)?
  private var markTapAction: ((Int, CGRect, URL?) -> Void)?
  private var touchTracker: UILongPressGestureRecognizer?
  private var touchStart: (time: TimeInterval, point: CGPoint)?
  /// Where the last touch began, so a tapped link can tell whether it landed on a mark.
  private(set) var lastTouch: CGPoint?
  /// Whether the page has any painted marks to hit.
  var hasPaintedMarks = false

  func setSelectionActions(
    owner: UUID, action: @escaping (ReaderSelectionAction, PageSelection) -> Void, failure: @escaping (String) -> Void,
    openLink: @escaping (URL) -> Void
  ) {
    selectionOwner = owner
    selectionAction = action
    selectionFailure = failure
    linkAction = openLink
  }

  /// False when no Reader owns the view, so the link still goes somewhere.
  func openLink(_ url: URL) -> Bool {
    guard let linkAction else { return false }
    linkAction(url)
    return true
  }

  /// Readers can share this view, and SwiftUI runs the next Reader's `onAppear` before the last one's
  /// `onDisappear`, so only the current owner clears. The closures hold the Reader, which holds this view.
  func clearSelectionActions(owner: UUID) {
    guard selectionOwner == owner else { return }
    selectionOwner = nil
    selectionAction = nil
    selectionFailure = nil
    linkAction = nil
    markTapAction = nil
  }

  /// Reports a tap that lands on a painted mark, by its place in the painted list and its rectangle on the page.
  func setMarkTap(owner: UUID, action: @escaping (Int, CGRect, URL?) -> Void) {
    guard selectionOwner == owner else { return }
    markTapAction = action
    guard touchTracker == nil else { return }
    let tracker = UILongPressGestureRecognizer(target: self, action: #selector(touchChanged(_:)))
    tracker.minimumPressDuration = 0
    tracker.allowableMovement = 10
    tracker.cancelsTouchesInView = false
    tracker.delegate = self
    addGestureRecognizer(tracker)
    touchTracker = tracker
  }

  @objc private func touchChanged(_ tracker: UILongPressGestureRecognizer) {
    switch tracker.state {
    case .began:
      let point = tracker.location(in: self)
      touchStart = (ProcessInfo.processInfo.systemUptime, point)
      lastTouch = point
    case .ended:
      // A quick touch that stayed put is a tap. A link's tap reaches the same card through `openLinkUnlessMark`.
      let end = tracker.location(in: self)
      guard let start = touchStart, ProcessInfo.processInfo.systemUptime - start.time < 0.5,
        hypot(end.x - start.point.x, end.y - start.point.y) < 10 else { return }
      Task { _ = await reportMarkHit(at: start.point) }
    default:
      break
    }
  }

  /// True, and the card opens, when the point is on a painted mark.
  func reportMarkHit(at point: CGPoint?, link: URL? = nil) async -> Bool {
    guard hasPaintedMarks, let point, let markTapAction else { return false }
    let result = try? await callAsyncJavaScript(
      MarkUpHighlightScript.hit, arguments: ["x": point.x, "y": point.y, "width": bounds.width],
      in: nil, contentWorld: .defaultClient)
    guard let hit = result as? [String: Any], let index = hit["mark"] as? Int else { return false }
    let number = { (key: String) in (hit[key] as? Double) ?? 0 }
    let rect = CGRect(x: number("x"), y: number("y"), width: number("width"), height: number("height"))
    markTapAction(index, rect, link)
    return true
  }

  /// A marked link shows its card, not the page; any other link goes where it always did.
  func openLinkUnlessMark(_ url: URL, open: @escaping @MainActor (URL) -> Void) {
    guard hasPaintedMarks else { return open(url) }
    // Only a touch goes with this activation; a keyboard's link activation has none.
    let point = lastTouch
    lastTouch = nil
    Task {
      if await reportMarkHit(at: point, link: url) { return }
      open(url)
    }
  }

  override func buildMenu(with builder: any UIMenuBuilder) {
    super.buildMenu(with: builder)
    guard builder.menu(for: .standardEdit) != nil else { return }
    let actions = [
      action("Add Note", .note), action("Keep as Find", .find), action("Teach Cockpit", .teach),
    ]
    builder.insertChild(UIMenu(options: .displayInline, children: actions), atStartOfMenu: .standardEdit)
  }

  private func action(_ title: String, _ action: ReaderSelectionAction) -> UIAction {
    UIAction(title: title) { [weak self] _ in
      guard let self else { return }
      Task { @MainActor in
        do {
          let result = try await self.callAsyncJavaScript(
            PageSelectionScript.source, arguments: [:], in: nil, contentWorld: .defaultClient)
          let selection = PageSelectionScript.decode(result)
          guard !selection.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
          self.selectionAction?(action, selection)
        } catch {
          self.selectionFailure?(error.localizedDescription)
        }
      }
    }
  }
}

extension EmailSelectionWebView: UIGestureRecognizerDelegate {
  nonisolated func gestureRecognizer(
    _ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
  ) -> Bool { true }
}
