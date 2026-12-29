import CockpitCore
import Observation
import os
import SwiftUI
import UIKit
import WebKit

enum TodayOriginalReaderConfiguration {
  /// The original email design may load remote images and fonts for fidelity. JavaScript,
  /// navigation, cookies, and persistent web data remain disabled below.
  static let loadRemoteContent = true

  static func sanitizedHTML(_ rawHTML: String, adjustmentStep: Int = 0) -> TodayOriginalHTML.SanitizedHTML {
    TodayOriginalHTML.sanitizedForWebView(
      rawHTML, adjustmentStep: adjustmentStep, loadRemoteContent: loadRemoteContent)
  }
}

enum QuickLookSignposts {
  static let signposter = OSSignposter(subsystem: "com.jonphillips.cockpit", category: "QuickLook")
}

@Observable
@MainActor
final class TodayOriginalWebViewStore {
  @ObservationIgnored private let preparation = QuickLookHTMLPreparation {
    TodayOriginalReaderConfiguration.sanitizedHTML($0.rawHTML, adjustmentStep: $0.adjustmentStep)
  }
  @ObservationIgnored private var generation = UUID()
  @ObservationIgnored private var requested: QuickLookHTMLRequest?
  @ObservationIgnored private var currentID: ContentPiece.ID?
  @ObservationIgnored private let tapLoader = QuickLookTapLoader()
  @ObservationIgnored private var navigation: WKNavigation?
  @ObservationIgnored private var sheetIntervalEnded = false
  @ObservationIgnored private var pageIntervalEnded = false
  @ObservationIgnored private var tapIntervals: (OSSignpostIntervalState, OSSignpostIntervalState)?
  /// The email whose page has committed. A Reader shows the web view only for its own email, so a
  /// store shared across emails never shows the previous one.
  private(set) var visiblePageID: ContentPiece.ID?
  private static let processPool = WKProcessPool()
  @ObservationIgnored private var contentSizeObservation: NSKeyValueObservation?
  @ObservationIgnored private var loadedHTML: String?
  @ObservationIgnored private var loadedRawHTML: String?
  @ObservationIgnored private let navigationCoordinator: TodayOriginalWebViewCoordinator
  @ObservationIgnored let webView: WKWebView

  private(set) var contentHeight: CGFloat = 44
  private(set) var designWidth: Double?
  private(set) var viewportWidth: CGFloat = 0
  private(set) var emailPresentationKind: EmailPresentation.Kind?
  private(set) var supportsDarkAppearance = false
  private(set) var paintsOwnBackground = false
  private(set) var blockingReport = EmailHTMLBlockingReport()

  init() {
    let configuration = WKWebViewConfiguration()
    configuration.processPool = Self.processPool
    configuration.websiteDataStore = .nonPersistent()
    configuration.defaultWebpagePreferences.allowsContentJavaScript = false
    configuration.defaultWebpagePreferences.preferredContentMode = .mobile

    let webView = WKWebView(frame: .zero, configuration: configuration)
    let navigationCoordinator = TodayOriginalWebViewCoordinator()
    webView.navigationDelegate = navigationCoordinator
    webView.uiDelegate = navigationCoordinator
    webView.allowsBackForwardNavigationGestures = false
    webView.scrollView.isScrollEnabled = false
    webView.scrollView.bounces = false

    self.webView = webView
    self.navigationCoordinator = navigationCoordinator
    navigationCoordinator.didCommit = { [weak self] navigation in
      guard let self, self.navigation === navigation else { return }
      self.visiblePageID = self.currentID
    }
    navigationCoordinator.didFinish = { [weak self] navigation in
      guard let self, self.navigation === navigation else { return }
      self.finishPageInterval()
    }
    contentSizeObservation = webView.scrollView.observe(\.contentSize, options: [.initial, .new]) {
      [weak self] _, _ in
      Task { @MainActor [weak self] in
        guard let self else { return }
        self.contentHeight = max(44, self.webView.scrollView.contentSize.height)
      }
    }
  }

  func reportViewportWidth(_ width: CGFloat) {
    guard width > 0, viewportWidth != width else { return }
    viewportWidth = width
  }
}

extension TodayOriginalWebViewStore {
  func beginQuickLook(id: ContentPiece.ID, isTap: Bool = true) {
    cancelTapIntervals()
    if isTap {
      sheetIntervalEnded = false
      pageIntervalEnded = false
      tapIntervals = (
        QuickLookSignposts.signposter.beginInterval("Tap to sheet appeared"),
        QuickLookSignposts.signposter.beginInterval("Tap to page finished")
      )
    }
    if currentID == id, requested != nil || tapLoader.pendingID == id {
      if visiblePageID == id { finishPageInterval() }
      return
    }
    generation = UUID()
    preparation.invalidate()
    requested = nil
    currentID = id
    visiblePageID = nil
    webView.stopLoading()
    navigation = nil
    tapLoader.start(id: id) { [weak self] request in
      guard let self else { return }
      guard let request else {
        self.cancelPageInterval()
        return
      }
      self.load(id: id, rawHTML: request.rawHTML, adjustmentStep: request.adjustmentStep)
    }
  }

  private func cancelPageInterval() {
    guard let intervals = tapIntervals, !pageIntervalEnded else { return }
    pageIntervalEnded = true
    QuickLookSignposts.signposter.endInterval("Tap to page finished", intervals.1, "cancelled")
    if sheetIntervalEnded { tapIntervals = nil }
  }

  private func cancelTapIntervals() {
    guard let intervals = tapIntervals else { return }
    if !sheetIntervalEnded { QuickLookSignposts.signposter.endInterval("Tap to sheet appeared", intervals.0) }
    cancelPageInterval()
    tapIntervals = nil
  }

  private func finishPageInterval() {
    guard let intervals = tapIntervals, !pageIntervalEnded else { return }
    pageIntervalEnded = true
    QuickLookSignposts.signposter.endInterval("Tap to page finished", intervals.1)
    if sheetIntervalEnded { tapIntervals = nil }
  }

  func sheetAppeared() {
    guard let intervals = tapIntervals, !sheetIntervalEnded else { return }
    sheetIntervalEnded = true
    QuickLookSignposts.signposter.endInterval("Tap to sheet appeared", intervals.0)
    if pageIntervalEnded { tapIntervals = nil }
  }

  func load(id: ContentPiece.ID, rawHTML: String, adjustmentStep: Int = 0) {
    let request = QuickLookHTMLRequest(rawHTML: rawHTML, adjustmentStep: adjustmentStep)
    // The Reader joins the tap's database read and preparation.
    guard !tapLoader.join(id: id, with: request) else { return }
    if currentID != id {
      currentID = id
      tapLoader.cancel()
      requested = nil
      preparation.invalidate()
      navigation = nil
      webView.stopLoading()
      visiblePageID = nil
    }
    guard requested != request else { return }
    let sameMessage = loadedRawHTML == rawHTML && visiblePageID == id
    if !sameMessage { visiblePageID = nil }
    prepareForLoading(rawHTML: rawHTML)
    requested = request
    generation = UUID()
    let token = generation
    let signpost = QuickLookSignposts.signposter.beginInterval("Prepare", id: QuickLookSignposts.signposter.makeSignpostID())
    Task {
      guard generation == token else {
        QuickLookSignposts.signposter.endInterval("Prepare", signpost)
        return
      }
      let sanitized = await preparation.prepare(request)
      QuickLookSignposts.signposter.endInterval("Prepare", signpost)
      guard generation == token, let sanitized else { return }
      designWidth = sanitized.designWidth
      emailPresentationKind = sanitized.presentationKind
      supportsDarkAppearance = sanitized.supportsDarkAppearance
      paintsOwnBackground = sanitized.paintsOwnBackground
      blockingReport = sanitized.blockingReport
      if loadedHTML == sanitized.html, loadedRawHTML == rawHTML, visiblePageID == id { return }
      webView.stopLoading()
      if !sameMessage {
        webView.scrollView.setContentOffset(.zero, animated: false)
        contentHeight = 44
      }
      navigationCoordinator.allowNextInitialLoad = true
      loadedHTML = sanitized.html
      loadedRawHTML = rawHTML
      navigation = webView.loadHTMLString(sanitized.html, baseURL: nil)
    }
  }

  func prepareForLoading(rawHTML: String) {
    guard loadedRawHTML != rawHTML else { return }
    designWidth = nil
    emailPresentationKind = nil
    supportsDarkAppearance = false
    paintsOwnBackground = false
    blockingReport = EmailHTMLBlockingReport()
  }
}

@MainActor
private final class TodayOriginalWebViewCoordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
  var allowNextInitialLoad = false
  var didCommit: ((WKNavigation?) -> Void)?
  var didFinish: ((WKNavigation?) -> Void)?

  func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
    didCommit?(navigation)
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    didFinish?(navigation)
  }

  func webView(
    _ webView: WKWebView,
    decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
  ) {
    // loadHTMLString uses .other. Once it is admitted, only a user tap on an approved external
    // scheme may leave the app; the web view itself never follows links.
    let isInitialLoad = allowNextInitialLoad && navigationAction.navigationType == .other
    allowNextInitialLoad = false
    if isInitialLoad {
      decisionHandler(.allow)
    } else {
      openExternally(navigationAction.request.url, isUserActivated: navigationAction.navigationType == .linkActivated)
      decisionHandler(.cancel)
    }
  }

  func webView(
    _ webView: WKWebView,
    createWebViewWith configuration: WKWebViewConfiguration,
    for navigationAction: WKNavigationAction,
    windowFeatures: WKWindowFeatures
  ) -> WKWebView? {
    openExternally(navigationAction.request.url, isUserActivated: navigationAction.navigationType == .linkActivated)
    return nil
  }

  private func openExternally(_ url: URL?, isUserActivated: Bool) {
    guard let url = EmailLinkPolicy.externalURL(for: url, isUserActivated: isUserActivated) else { return }
    UIApplication.shared.open(url)
  }
}

struct TodayOriginalWebView: UIViewRepresentable {
  let webView: WKWebView

  func makeUIView(context: Context) -> WKWebView { webView }

  func updateUIView(_ webView: WKWebView, context: Context) {}
}
