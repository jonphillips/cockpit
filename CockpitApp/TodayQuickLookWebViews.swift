import CockpitCore
import Observation
import SwiftUI

/// Owns the visible reader and the single page loaded ahead of it.
@MainActor
@Observable
final class TodayQuickLookWebViews {
  private(set) var visible = TodayOriginalWebViewStore()
  private(set) var spare = TodayOriginalWebViewStore()
  var displayID: ContentPiece.ID? { reader.displayID }
  private var lifecycle = TodayQuickLookPreloadLifecycle()
  private var generation = UUID()
  private var reader = TodayQuickLookReaderLifecycle()

  init() {
    spare.isOnScreen = false
  }

  func open(_ id: ContentPiece.ID, isTap: Bool) {
    visible.isOnScreen = true
    let token = reader.open(id)
    generation = UUID()
    if spare.finishedPageID == id {
      spare.beginQuickLook(id: id, isTap: isTap)
      Task {
        let request = try? await QuickLookHTMLRequest.load(for: id)
        let result = reader.completeOpening(
          id, token: token, request: request, loadedID: spare.finishedPageID,
          loadedRequest: spare.finishedRequest, finished: spare.finishedPageID != nil, preload: &lifecycle)
        switch result {
        case .obsolete:
          return
        case .trade:
          swap(&visible, &spare)
          visible.isOnScreen = true
          spare.isOnScreen = false
          spare.clearPage()
        case .loadVisible:
          spare.clearPage()
          visible.beginQuickLook(id: id, isTap: isTap)
        }
      }
    } else {
      visible.beginQuickLook(id: id, isTap: isTap)
      reader.show(id, token: token)
    }
  }

  func close() {
    if reader.close(preload: &lifecycle) {
      generation = UUID()
      spare.clearPage()
    }
    visible.isOnScreen = false
  }

  func isOpening(_ id: ContentPiece.ID) -> Bool { reader.openingID == id }

  func readerAppeared(_ id: ContentPiece.ID) { reader.readerAppeared(id) }

  func takeLeave(_ id: ContentPiece.ID) -> Bool { reader.takeLeave(id) }

  func clearOpened() { reader.clearOpened() }

  /// Called when Today, the session, or the visible page changes.
  func updateCandidate(_ id: ContentPiece.ID?, visiblePageFinished: Bool) {
    guard reader.canUpdatePreload() else { return }
    let effect = lifecycle.update(id, visiblePageFinished: visiblePageFinished)
    guard effect != .keep else { return }
    generation = UUID()
    spare.clearPage()
    guard case let .load(target) = effect else { return }
    let token = generation
    Task {
      let request = try? await TodayQuickLookPreloadLifecycle.read(target)
      guard generation == token, lifecycle.isCurrent(target), let request else { return }
      spare.load(id: target, rawHTML: request.rawHTML, adjustmentStep: request.adjustmentStep)
    }
  }

  func discardSpare() {
    generation = UUID()
    lifecycle.discard()
    spare.clearPage()
  }
}
