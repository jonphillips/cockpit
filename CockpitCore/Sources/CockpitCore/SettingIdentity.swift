import Foundation

enum SettingIdentity {
  static func id(_ table: String, _ key: String) -> UUID {
    let normalized = table == "contentRoleRoutingRules" ? CurationRouting.canonicalLocator(key) : key
    return ContentIdentity.uuidV5(
      namespace: ContentIdentity.cockpitNamespace,
      name: table + ":" + ContentIdentity.normalizeText(normalized))
  }
}
