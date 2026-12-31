import Foundation

/// Where a link leaving a Reader goes: Cockpit's browser, or the system (mail and Apple News).
public enum LinkRoute: Equatable, Sendable {
  case browser(URL)
  case system(URL)

  /// Nil for anything that isn't an ordinary web or mail link.
  public init?(url: URL?) {
    guard let url = EmailLinkPolicy.externalURL(for: url, isUserActivated: true),
      let scheme = url.scheme?.lowercased()
    else { return nil }
    self = scheme == "mailto" || url.host()?.lowercased() == "apple.news" ? .system(url) : .browser(url)
  }
}
