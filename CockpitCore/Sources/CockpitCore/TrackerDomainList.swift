import Foundation

/// The EasyPrivacy snapshot Cockpit uses for deterministic pre-display tracker blocking.
public enum TrackerDomainList {
  static let domains: Set<String> = {
    guard let url = Bundle.module.url(
      forResource: "easyprivacy-tracker-domains", withExtension: "txt"),
      let text = try? String(contentsOf: url, encoding: .utf8)
    else { return [] }
    return Set(text.split(whereSeparator: \.isNewline).compactMap { line in
      let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !value.isEmpty, !value.hasPrefix("#") else { return nil }
      return canonicalDomain(value)
    })
  }()

  /// Filters EasyPrivacy to domain-only network rules with no exception or path syntax.
  public static func parseEasyPrivacy(_ text: String) -> [String] {
    let pattern = #"^\|\|([a-z0-9.-]+)\^(?:\$([a-z-]+(?:,[a-z-]+)*))?$"#
    guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
      return []
    }
    var domains = Set<String>()
    for line in text.split(whereSeparator: \.isNewline) {
      let rule = line.trimmingCharacters(in: .whitespacesAndNewlines)
      let range = NSRange(rule.startIndex..<rule.endIndex, in: rule)
      guard let match = regex.firstMatch(in: rule, range: range),
        let domainRange = Range(match.range(at: 1), in: rule)
      else { continue }
      if match.range(at: 2).location != NSNotFound,
        let optionsRange = Range(match.range(at: 2), in: rule)
      {
        let options = Set(rule[optionsRange].lowercased().split(separator: ",").map(String.init))
        guard !options.isEmpty, options.isSubset(of: ["third-party", "image"]) else { continue }
      }
      let domain = canonicalDomain(String(rule[domainRange]))
      guard isValidDomain(domain) else { continue }
      domains.insert(domain)
    }
    return domains.sorted()
  }

  /// Returns the matching listed tracker domain, excluding IP hosts and lookalike suffixes.
  public static func trackerDomain(in value: String) -> String? {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    let urlText = trimmed.hasPrefix("//") ? "https:\(trimmed)" : trimmed
    guard let components = URLComponents(string: urlText),
      let rawHost = components.host
    else { return nil }
    let host = canonicalDomain(rawHost)
    guard isValidDomain(host), !isIPAddress(host) else { return nil }
    return domains
      .filter { host == $0 || host.hasSuffix(".\($0)") }
      .max(by: { $0.count < $1.count })
  }

  static func trackerDomain(in value: String, domains: Set<String>) -> String? {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    let urlText = trimmed.hasPrefix("//") ? "https:\(trimmed)" : trimmed
    guard let components = URLComponents(string: urlText), let rawHost = components.host else { return nil }
    let host = canonicalDomain(rawHost)
    guard isValidDomain(host), !isIPAddress(host) else { return nil }
    return domains.filter { host == $0 || host.hasSuffix(".\($0)") }
      .max(by: { $0.count < $1.count })
  }

  private static func canonicalDomain(_ value: String) -> String {
    value.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
  }

  private static func isValidDomain(_ value: String) -> Bool {
    guard !isIPAddress(value) else { return false }
    let labels = value.split(separator: ".", omittingEmptySubsequences: false)
    guard labels.count >= 2 else { return false }
    return labels.allSatisfy { label in
      !label.isEmpty && label.count <= 63 && label.first != "-" && label.last != "-"
        && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }
  }

  private static func isIPAddress(_ host: String) -> Bool {
    host.split(separator: ".").count == 4
      && host.split(separator: ".").allSatisfy { UInt8($0) != nil }
  }
}
