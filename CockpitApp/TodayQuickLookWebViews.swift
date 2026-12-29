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
  private var candidateID: ContentPiece.ID?
  private var generation = UUID()
  private var opening = UUID()
  private var isOpening = false

  init() {
    spare.isOnScreen = false
  }

  func open(_ id: ContentPiece.ID, isTap: Bool) {
    visible.isOnScreen = true
    opening = UUID()
    let token = opening
    isOpening = true
    displayID = nil
    generation = UUID()
    if spare.finishedPageID == id {
      Task {
        let request = try? await QuickLookHTMLRequest.load(for: id)
        guard opening == token else { return }
        if let request, TodayQuickLookPreload.canTrade(
          loadedID: spare.finishedPageID, loadedRequest: spare.finishedRequest,
          finished: spare.finishedPageID != nil, id: id, request: request
        ) {
          swap(&visible, &spare)
          visible.isOnScreen = true
          spare.isOnScreen = false
          spare.clearPage()
          candidateID = nil
          visible.beginQuickLook(id: id, isTap: isTap)
        } else {
          visible.beginQuickLook(id: id, isTap: isTap)
        }
        displayID = id
        isOpening = false
      }
    } else {
      visible.beginQuickLook(id: id, isTap: isTap)
      displayID = id
      isOpening = false
    }
  }

  func close() {
    opening = UUID()
    isOpening = false
    displayID = nil
    visible.isOnScreen = false
  }

  /// Called when Today, the session, or the visible page changes.
  func updateCandidate(_ id: ContentPiece.ID?, visiblePageFinished: Bool) {
    guard !isOpening else { return }
    let target = TodayQuickLookPreload.target(id, visiblePageFinished: visiblePageFinished)
    guard target != candidateID else { return }
    generation = UUID()
    candidateID = target
    spare.clearPage()
    guard let target else { return }
    let token = generation
    Task {
      let request = try? await QuickLookHTMLRequest.load(for: target)
      guard generation == token, let request else { return }
      spare.load(id: target, rawHTML: request.rawHTML, adjustmentStep: request.adjustmentStep)
    }
  }

  func discardSpare() {
    generation = UUID()
    candidateID = nil
    spare.clearPage()
  }
}
