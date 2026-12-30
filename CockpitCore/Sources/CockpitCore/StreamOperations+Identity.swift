import Foundation
import SQLiteData

extension StreamOperations {
  static func normalizedLocator(_ locator: String, transport: StreamTransport) -> String {
    let trimmed = locator.trimmingCharacters(in: .whitespacesAndNewlines)
    if transport == .gmail { return GmailSeriesKey.normalizedListID(trimmed) ?? "" }
    if transport != .gmail, let url = URL(string: trimmed), let normalized = ContentIdentity.normalizedURLString(url) {
      return normalized
    }
    return ContentIdentity.normalizeText(trimmed)
  }

  static func areaIdentity(_ name: String) -> UUID {
    ContentIdentity.uuidV5(namespace: ContentIdentity.cockpitNamespace, name: "interest-area:" + ContentIdentity.normalizeText(name))
  }

  static func availableStreamID(locator: String, transport: StreamTransport, in db: Database) throws -> UUID {
    let key = "stream:" + transport.rawValue + ":" + normalizedLocator(locator, transport: transport)
    var suffix = 0
    while true {
      let name = suffix == 0 ? key : "stream-suffixed:" + String(suffix) + ":" + key
      let id = ContentIdentity.uuidV5(namespace: ContentIdentity.cockpitNamespace, name: name)
      if try Stream.find(id).fetchOne(db) == nil { return id }
      suffix += 1
    }
  }

}
