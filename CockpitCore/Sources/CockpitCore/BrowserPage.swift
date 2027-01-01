import Foundation

public struct PageSelection: Equatable, Sendable {
  public var text: String
  public var links: [URL]

  public init(text: String, links: [URL] = []) {
    self.text = text
    self.links = links
  }
}

/// What the browser can read of the page on screen. Every read happens when an action is tapped.
public struct BrowserPage: Sendable {
  public var url: @MainActor @Sendable () -> URL?
  public var title: @MainActor @Sendable () -> String
  public var selection: @MainActor @Sendable () async -> PageSelection
  public var dom: @MainActor @Sendable () async -> String?

  public init(
    url: @escaping @MainActor @Sendable () -> URL?, title: @escaping @MainActor @Sendable () -> String,
    selection: @escaping @MainActor @Sendable () async -> PageSelection,
    dom: @escaping @MainActor @Sendable () async -> String?
  ) {
    self.url = url
    self.title = title
    self.selection = selection
    self.dom = dom
  }
}

/// The page as it was when an action was tapped, so a form saves what Jon was looking at.
public struct PageCapture: Equatable, Sendable, Identifiable {
  public let id: UUID
  public let url: URL
  public let title: String
  /// Nil when nothing was selected.
  public let passage: String?
  public let links: [URL]
  public let html: String?
}

public enum PageSelectionScript {
  /// Reads selected text and intersecting HTTP(S) anchors in document order.
  public static let source = #"""
    return (() => {
      const selection = window.getSelection();
      const text = selection ? selection.toString() : "";
      const links = [];
      if (selection && selection.rangeCount) {
        const range = selection.getRangeAt(0);
        for (const anchor of document.querySelectorAll("a[href]")) {
          try {
            if (!range.intersectsNode(anchor)) continue;
            const url = new URL(anchor.getAttribute("href"), document.baseURI);
            if ((url.protocol === "http:" || url.protocol === "https:") && !links.includes(url.href)) {
              links.push(url.href);
            }
          } catch (_) {}
        }
      }
      return { text, links };
    })()
    """#

  public static func decode(_ value: Any?) -> PageSelection {
    guard let value = value as? [String: Any] else { return PageSelection(text: "") }
    let text = value["text"] as? String ?? ""
    let rawLinks = value["links"] as? [String] ?? []
    var seen = Set<String>()
    let links = rawLinks.compactMap { raw -> URL? in
      guard let url = URL(string: raw), url.host != nil,
        ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
        seen.insert(url.absoluteString).inserted else { return nil }
      return url
    }
    return PageSelection(text: text, links: links)
  }
}
