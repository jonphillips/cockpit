import CockpitCore
import LazyState
import SwiftUI
import WebExtractorKit
import WebKit

/// Cockpit's own browser. Its website data store persists, so a subscription stays signed in.
struct BrowserView: View {
  let model: BrowserModel
  @LazyState private var page: WebPage
  @Environment(\.dismiss) private var dismiss

  init(model: BrowserModel) {
    self.model = model
    _page = LazyState { WebPage.browser() }
  }

  var body: some View {
    NavigationStack {
      WebBrowserView(page: page, initialURL: model.loadURL) { _ in
        EmptyView()
      } home: { _ in
        ContentUnavailableView(
          "Browse", systemImage: "safari", description: Text("Tap the address bar to go somewhere."))
      }
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close") { dismiss() }
        }
        ToolbarItem(placement: .primaryAction) {
          Button("Open in Safari", systemImage: "safari") {
            if let url = model.safariURL(currentPage: page.url) { UIApplication.shared.open(url) }
          }
          .labelStyle(.titleAndIcon)
          .disabled(model.safariURL(currentPage: page.url) == nil)
        }
      }
    }
  }
}

extension EnvironmentValues {
  /// Set by a parent that covers a Reader with something that takes typing, which the Reader can't see.
  @Entry var suppressesReaderShortcuts = false
}
