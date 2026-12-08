import CockpitCore
import Observation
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

@Observable
@MainActor
final class TodayOriginalWebViewStore {
  private static let processPool = WKProcessPool()
  @ObservationIgnored private var contentSizeObservation: NSKeyValueObservation?
  @ObservationIgnored private var loadedHTML: String?
  @ObservationIgnored private var loadedRawHTML: String?
  @ObservationIgnored private var loadedAdjustmentStep = 0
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
    contentSizeObservation = webView.scrollView.observe(\.contentSize, options: [.initial, .new]) {
      [weak self] _, _ in
      Task { @MainActor [weak self] in
        guard let self else { return }
        self.contentHeight = max(44, self.webView.scrollView.contentSize.height)
      }
    }
  }

  func load(rawHTML: String, adjustmentStep: Int = 0) {
    prepareForLoading(rawHTML: rawHTML)
    let sanitized = TodayOriginalReaderConfiguration.sanitizedHTML(
      rawHTML, adjustmentStep: adjustmentStep)
    designWidth = sanitized.designWidth
    emailPresentationKind = sanitized.presentationKind
    supportsDarkAppearance = sanitized.supportsDarkAppearance
    paintsOwnBackground = sanitized.paintsOwnBackground
    blockingReport = sanitized.blockingReport
    guard loadedHTML != sanitized.html else { return }
    let isSameMessageAdjustment = loadedRawHTML == rawHTML && loadedAdjustmentStep != adjustmentStep
    webView.stopLoading()
    if !isSameMessageAdjustment {
      webView.scrollView.setContentOffset(.zero, animated: false)
      contentHeight = 44
    }
    navigationCoordinator.allowNextInitialLoad = true
    loadedHTML = sanitized.html
    loadedRawHTML = rawHTML
    loadedAdjustmentStep = adjustmentStep
    webView.loadHTMLString(sanitized.html, baseURL: nil)
  }

  func prepareForLoading(rawHTML: String) {
    guard loadedRawHTML != rawHTML else { return }
    designWidth = nil
    emailPresentationKind = nil
    supportsDarkAppearance = false
    paintsOwnBackground = false
    blockingReport = EmailHTMLBlockingReport()
  }

  func reportViewportWidth(_ width: CGFloat) {
    guard width > 0, viewportWidth != width else { return }
    viewportWidth = width
  }
}

@MainActor
private final class TodayOriginalWebViewCoordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
  var allowNextInitialLoad = false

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
