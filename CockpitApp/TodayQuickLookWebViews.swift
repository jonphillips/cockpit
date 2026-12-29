import CockpitCore
import Observation
import SwiftUI

/// Owns the visible reader and the single page loaded ahead of it.
@MainActor
@Observable
final class TodayQuickLookWebViews {
  private(set) var visible = TodayOriginalWebViewStore()
  private(set) var spare = TodayOriginalWebViewStore()
  private(set) var displayID: ContentPiece.ID?
  private var lifecycle = TodayQuickLookPreloadLifecycle()
  private var generation = UUID()
  private var opening = UUID()
  private var openingID: ContentPiece.ID?
  private var openedIDs: Set<ContentPiece.ID> = []

  init() {
    spare.isOnScreen = false
  }

  func open(_ id: ContentPiece.ID, isTap: Bool) {
    visible.isOnScreen = true
    opening = UUID()
    let token = opening
    openingID = id
    displayID = nil
    generation = UUID()
    if spare.finishedPageID == id {
      spare.beginQuickLook(id: id, isTap: isTap)
      Task {
        let request = try? await QuickLookHTMLRequest.load(for: id)
        guard opening == token else { return }
        if let request, lifecycle.trade(
          id: id, request: request, loadedID: spare.finishedPageID,
          loadedRequest: spare.finishedRequest, finished: spare.finishedPageID != nil
        ) {
          swap(&visible, &spare)
          visible.isOnScreen = true
          spare.isOnScreen = false
          spare.clearPage()
        } else {
          spare.clearPage()
          lifecycle.discard()
          visible.beginQuickLook(id: id, isTap: isTap)
        }
        displayID = id
        openingID = nil
      }
    } else {
      visible.beginQuickLook(id: id, isTap: isTap)
      displayID = id
      openingID = nil
    }
  }

  func close() {
    if openingID != nil { discardSpare() }
    opening = UUID()
    openingID = nil
    displayID = nil
    visible.isOnScreen = false
  }

  func isOpening(_ id: ContentPiece.ID) -> Bool { openingID == id }

  func readerAppeared(_ id: ContentPiece.ID) { openedIDs.insert(id) }

  func takeLeave(_ id: ContentPiece.ID) -> Bool { openedIDs.remove(id) != nil }

  func clearOpened() { openedIDs.removeAll() }

  /// Called when Today, the session, or the visible page changes.
  func updateCandidate(_ id: ContentPiece.ID?, visiblePageFinished: Bool) {
    guard openingID == nil else { return }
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
