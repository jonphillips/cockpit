import GRDB
import SQLiteData

extension CockpitMigrations {
  static func registerSenderTreatmentRoutingMigration(in migrator: inout DatabaseMigrator) {
    migrator.registerMigration("M6 migrate sender treatment corrections to content roles") { db in
      let existing = Set(try String.fetchAll(db, sql: "SELECT locator FROM contentRoleRoutingRules")
        .map(CurationRouting.canonicalLocator))
      for row in try Row.fetchAll(db, sql: "SELECT senderKey, treatment FROM emailSenderTreatmentOverrides") {
        let treatment: String = row["treatment"]
        let role: String
        switch treatment {
        case "grab-bag": role = "grab-bag"
        case "offer": role = "offers"
        default: continue
        }
        let key: String = row["senderKey"]
        let locator = CurationRouting.canonicalLocator(key)
        guard !existing.contains(locator) else { continue }
        try db.execute(
          sql: "INSERT INTO contentRoleRoutingRules (locator, role, isFollowed, isMuted) VALUES (?, ?, 1, 0)",
          arguments: [locator, role])
      }
    }
  }
}
