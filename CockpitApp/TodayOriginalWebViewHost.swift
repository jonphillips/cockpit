import CockpitCore
import os
import SwiftUI
import UIKit
import WebKit

@MainActor
final class TodayOriginalWebViewCoordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
  var loadAllowance = EmailPageLoadAllowance()
  var didCommit: ((WKNavigation?) -> Void)?
  var didFinish: ((WKNavigation?) -> Void)?
  var didTerminate: (() -> Void)?

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    loadAllowance.reset()
    didTerminate?()
  }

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
    if loadAllowance.admit(isAppLoad: navigationAction.navigationType == .other) {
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

extension TodayOriginalWebViewStore {
  /// The width `ReaderBodyView` gives this email: a letter keeps the reading measure.
  func readerWidth(in available: CGFloat) -> CGFloat {
    guard case .letter? = emailPresentationKind else { return available }
    let zoom = EmailFitZoom.bandedZoom(
      designWidth: designWidth, viewportWidth: Double(available), adjustmentStep: adjustmentStep)
    return min(available, Theme.readingMeasure * CGFloat(zoom))
  }
}

struct TodayOriginalWebView: UIViewRepresentable {
  let webView: WKWebView

  func makeUIView(context: Context) -> UIView {
    let host = UIView()
    attach(to: host)
    return host
  }

  func updateUIView(_ host: UIView, context: Context) { attach(to: host) }

  private func attach(to host: UIView) {
    guard webView.superview !== host else { return }
    webView.removeFromSuperview()
    webView.translatesAutoresizingMaskIntoConstraints = false
    host.addSubview(webView)
    NSLayoutConstraint.activate([
      webView.leadingAnchor.constraint(equalTo: host.leadingAnchor),
      webView.trailingAnchor.constraint(equalTo: host.trailingAnchor),
      webView.topAnchor.constraint(equalTo: host.topAnchor),
      webView.bottomAnchor.constraint(equalTo: host.bottomAnchor),
    ])
  }
}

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

extension TodayOriginalWebViewStore {
  func reopenStoppedPage(id: ContentPiece.ID, rawHTML: String, adjustmentStep: Int) {
    guard stoppedPageID == id else { return }
    stoppedPageID = nil
    recovery.start(id)
    load(id: id, rawHTML: rawHTML, adjustmentStep: adjustmentStep)
  }
}
