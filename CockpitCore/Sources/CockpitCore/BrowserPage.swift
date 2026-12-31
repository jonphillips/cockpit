import Foundation

/// What the browser can read of the page on screen. Every read happens when an action is tapped.
public struct BrowserPage: Sendable {
  public var url: @MainActor @Sendable () -> URL?
  public var title: @MainActor @Sendable () -> String
  public var selection: @MainActor @Sendable () async -> String
  public var dom: @MainActor @Sendable () async -> String?

  public init(
    url: @escaping @MainActor @Sendable () -> URL?, title: @escaping @MainActor @Sendable () -> String,
    selection: @escaping @MainActor @Sendable () async -> String,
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
  public let html: String?
}
