import Foundation

/// What may be copied from a record into the chat export.
enum ChatExportText {
  private static let removedAddress = "[address removed]"

  private static let removedPath = "[path removed]"

  /// Trimmed text with every email address and local file path replaced. A path can hold spaces,
  /// so the rest of its line goes with it.
  static func scrubbed(_ value: String?) -> String? {
    value?.trimmedNonEmpty?
      .replacing(pathPattern) { "\($0.output.1)\(removedPath)" }
      .replacing(addressPattern, with: removedAddress)
  }

  /// A mail piece's publisher is its `From` header, so one holding an address is dropped whole.
  static func publisher(_ value: String?) -> String? {
    guard let value = value?.trimmedNonEmpty, !value.contains("@") else { return nil }
    return value
  }

  /// A web address with nothing that could identify who it was sent to: no user, query, or email
  /// address. Anything else, including a file path, is left out rather than trimmed.
  static func webURL(_ value: String?) -> String? {
    guard let value, let url = URL(string: value), KeptPageOperations.isWebPage(url),
      let normalized = ContentIdentity.normalizedURLString(url),
      let components = URLComponents(string: normalized),
      components.query == nil, components.user == nil, components.password == nil,
      (normalized.removingPercentEncoding ?? normalized).firstMatch(of: addressPattern) == nil
    else { return nil }
    return normalized
  }

  /// Also matches an address percent-encoded inside a link.
  private static var addressPattern: Regex<Substring> {
    /[^\s@<>()\[\]"',;:\/?=&]+(?:@|%(?:25)*40)[^\s@<>()\[\]"',;:\/?=&]+\.[^\s@<>()\[\]"',;:\/?=&.]+/
  }

  /// A `file:` URL or a device path, but not the same words inside a web address.
  private static var pathPattern: Regex<(Substring, Substring)> {
    /(^|[\s"'(\[<=:])(?:file:|~\/|\/(?:Users|private|var|Volumes|tmp|Library|Applications|System)\/)[^\n]*/
      .anchorsMatchLineEndings()
  }
}
