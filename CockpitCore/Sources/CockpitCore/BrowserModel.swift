import Foundation
import Observation

/// One session of Cockpit's browser. Opening or closing it changes nothing about the piece behind it:
/// no queue selection moves, so nothing that waits for Jon to leave a piece runs.
@MainActor
@Observable
public final class BrowserModel: Identifiable {
  /// Nil for Browse, which opens with nothing loaded.
  public let startURL: URL?
  /// Fixed when the browser opens, and kept however far Jon browses.
  public let excludesPassageFromExport: Bool

  public init(url: URL?, excludesPassageFromExport: Bool) {
    startURL = url
    self.excludesPassageFromExport = excludesPassageFromExport
  }

  /// App Transport Security blocks a cleartext load before the server can redirect it.
  public var loadURL: URL? {
    guard let startURL, startURL.scheme?.lowercased() == "http",
      var components = URLComponents(url: startURL, resolvingAgainstBaseURL: false)
    else { return startURL }
    components.scheme = "https"
    return components.url ?? startURL
  }

  /// The page on screen, or the link that opened the browser while nothing has loaded.
  public func safariURL(currentPage: URL?) -> URL? { currentPage ?? startURL }
}
