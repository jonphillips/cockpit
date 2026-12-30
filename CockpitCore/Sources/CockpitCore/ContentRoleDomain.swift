import Foundation
import Sharing
import SQLiteData

/// The surface section for a ContentPiece. This is deliberately separate from Gmail's
/// attention treatment and from Stream membership: delivery, treatment, and placement are
/// different axes.
public enum ContentRole: String, Codable, QueryBindable, CaseIterable, Hashable, Sendable {
  case forYou = "for-you"
  case transactional
  case dailyNews = "daily-news"
  case tech
  case opinion
  case arts
  case grabBag = "grab-bag"
  case food = "food"
  case wine
  case offers

  public enum RowOrder: String, CaseIterable, Equatable, Sendable {
    case newestFirst
    case byNewsletter

    public var displayName: String {
      switch self {
      case .newestFirst: "By Date"
      case .byNewsletter: "By Newsletter"
      }
    }
  }

  public var defaultRowOrder: RowOrder {
    switch self {
    case .opinion: .byNewsletter
    case .forYou, .transactional, .dailyNews, .tech, .arts, .grabBag, .food, .wine, .offers:
      .newestFirst
    }
  }

  public var isRowOrderSwitchable: Bool {
    switch self {
    case .opinion: true
    case .forYou, .transactional, .dailyNews, .tech, .arts, .grabBag, .food, .wine, .offers: false
    }
  }

  public func rowOrder(opinionChoice: RowOrder) -> RowOrder {
    isRowOrderSwitchable ? opinionChoice : defaultRowOrder
  }

  public var displayName: String {
    switch self {
    case .forYou: "For you"
    case .transactional: "Transactional"
    case .dailyNews: "Daily news"
    case .tech: "Tech"
    case .opinion: "Opinion"
    case .grabBag: "Grab-bag"
    case .arts: "Arts"
    case .food: "Food"
    case .wine: "Wine"
    case .offers: "Offers"
    }
  }

  public var sortOrder: Int {
    switch self {
    case .forYou: 0
    case .transactional: 1
    case .dailyNews: 2
    case .tech: 3
    case .opinion: 4
    case .grabBag: 5
    case .arts: 6
    case .food: 7
    case .wine: 8
    case .offers: 9
    }
  }
}

/// The one ordering rule for rows within a ContentRole section.
public enum ContentRoleRowOrdering {
  public static func precedes(
    order: ContentRole.RowOrder,
    newsletterName lhsName: String,
    arrivedAt lhsDate: Date,
    id lhsID: UUID,
    newsletterName rhsName: String,
    arrivedAt rhsDate: Date,
    id rhsID: UUID
  ) -> Bool {
    if order == .byNewsletter {
      let nameOrder = lhsName.compare(
        rhsName, options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
      if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
    }
    if lhsDate != rhsDate { return lhsDate > rhsDate }
    return lhsID.uuidString < rhsID.uuidString
  }
}

extension SharedKey where Self == AppStorageKey<ContentRole.RowOrder>.Default {
  public static var opinionRowOrder: Self {
    Self[.appStorage("cockpit-opinionRowOrder"), default: .byNewsletter]
  }
}

/// A deterministic locator rule. `role` records the intended destination even when a locator is
/// muted so Settings can later show the route that was silenced. Muted or unfollowed locators do
/// not produce a surface section. The table stores only explicit edits; seeded defaults remain in
/// `CurationRouting` so adding a new seed does not require a data migration.
@Table("contentRoleRoutingRules")
public struct ContentRoleRoutingRule: Codable, Equatable, Identifiable, Sendable {
  public let id: UUID
  public let locator: String
  public var role: ContentRole
  public var isFollowed: Bool
  public var isMuted: Bool

  public static func id(for key: String) -> UUID { SettingIdentity.id("contentRoleRoutingRules", CurationRouting.canonicalLocator(key)) }

  public init(
    locator: String, role: ContentRole, isFollowed: Bool = true, isMuted: Bool = false
  ) {
    self.id = Self.id(for: locator)
    self.locator = locator
    self.role = role
    self.isFollowed = isFollowed
    self.isMuted = isMuted
  }

  public var isRouted: Bool { isFollowed && !isMuted }
}
