import Foundation

/// Small deterministic parsing helpers for the raw headers retained on a Gmail Artifact.
enum GmailHeaderParser {
  static func senderName(from header: String?) -> String? {
    guard let header, let open = header.lastIndex(of: "<") else { return nil }
    return String(header[..<open])
      .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"")))
      .trimmedNonEmpty
  }

  static func sendingDomain(from header: String?) -> String? {
    let address = emailAddress(in: header)
    guard let at = address?.lastIndex(of: "@") else { return nil }
    return String(address![address!.index(after: at)...]).lowercased().trimmedNonEmpty
  }

  static func dkimDomain(from header: String?) -> String? {
    guard let header,
      let match = try? NSRegularExpression(pattern: "(?i)(?:^|;)\\s*d=([^;\\s]+)")
        .firstMatch(in: header, range: NSRange(header.startIndex..., in: header)),
      let range = Range(match.range(at: 1), in: header)
    else { return nil }
    return String(header[range]).lowercased().trimmedNonEmpty
  }

  static func recipientCount(in header: String?) -> Int {
    guard let header = header?.trimmedNonEmpty else { return 0 }
    return header.split(separator: ",").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
  }

  /// The first `https` address in a header such as `<mailto:…>, <https://…>`. A folded header can leave
  /// white space inside the angle brackets, which is not part of the address.
  static func webAddress(from header: String?) -> URL? {
    guard let header else { return nil }
    let bracketed = header.matches(of: /<([^<>]*)>/).map { String($0.output.1) }
    for candidate in bracketed.isEmpty ? [header] : bracketed {
      guard let url = URL(string: candidate.filter { !$0.isWhitespace }, encodingInvalidCharacters: false),
        url.scheme?.lowercased() == "https", url.host()?.isEmpty == false
      else { continue }
      return url
    }
    return nil
  }

  /// A stable sender address is the narrow correction key for S5. It deliberately avoids turning
  /// a broader domain/reputation heuristic into durable state.
  static func senderKey(from header: String?) -> String? {
    emailAddress(in: header)?.lowercased().trimmedNonEmpty
  }

  private static func emailAddress(in header: String?) -> String? {
    guard let header else { return nil }
    if let open = header.lastIndex(of: "<"), let close = header[open...].firstIndex(of: ">") {
      return String(header[header.index(after: open)..<close])
    }
    return header.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

extension String {
  var trimmedNonEmpty: String? {
    let value = trimmingCharacters(in: .whitespacesAndNewlines)
    return value.isEmpty ? nil : value
  }
}
