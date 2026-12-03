import Foundation
import SQLiteData

public struct PendingFindListRequest: FetchKeyRequest {
  @Selection
  struct SelectedFind: Equatable, Identifiable, Sendable {
    public let id: PendingFind.ID
    public let contentPieceID: ContentPiece.ID
    public let kind: String
    public let name: String
    public let descriptor: String
    public let rationale: String
    public let state: PendingFindState
    public let sourceURL: String?
    public let publishedAt: Date?
    public let createdAt: Date

    public var sortDate: Date { publishedAt ?? createdAt }

  }

  public struct Row: Equatable, Identifiable, Sendable {
    public let id: PendingFind.ID
    public let contentPieceID: ContentPiece.ID
    public let kind: String
    public let name: String
    public let descriptor: String
    public let rationale: String
    public let state: PendingFindState
    public let sourceURL: String?
    public let publishedAt: Date?
    public let createdAt: Date
    public let section: Section

    public var sortDate: Date { publishedAt ?? createdAt }

    fileprivate init(selection: SelectedFind, isOffer: Bool, isOnToday: Bool) {
      id = selection.id
      contentPieceID = selection.contentPieceID
      kind = selection.kind
      name = selection.name
      descriptor = selection.descriptor
      rationale = selection.rationale
      state = selection.state
      sourceURL = selection.sourceURL
      publishedAt = selection.publishedAt
      createdAt = selection.createdAt
      if selection.state == .pending, isOffer, !isOnToday {
        section = .dismissed
      } else {
        switch selection.state {
        case .pending: section = .needsDecision
        case .confirmed, .referred: section = .saved
        case .handedOff, .declined: section = .resolved
        case .dismissed: section = .dismissed
        }
      }
    }
  }

  public enum Section: Int, Equatable, Sendable {
    case needsDecision
    case saved
    case resolved
    case dismissed
  }

  public struct Value: Equatable, Sendable {
    public var rows: [Row] = []
    public init() {}
  }

  public var showDismissed: Bool

  public init(showDismissed: Bool = false) {
    self.showDismissed = showDismissed
  }

  public func fetch(_ db: Database) throws -> Value {
    let todayOfferIDs = Set(try TodayRequest().fetch(db).rows.compactMap { row in
      OfferPieces.isOffer(role: row.role, treatment: row.treatment) ? row.id : nil
    })
    let routing = try CurationRouting.snapshot(in: db)
    let findSelections = try PendingFind
      .join(ContentPiece.all) { $0.contentPieceID.eq($1.id) }
      .select {
        SelectedFind.Columns(
          id: $0.id, contentPieceID: $0.contentPieceID, kind: $0.kind, name: $0.name,
          descriptor: $0.descriptor, rationale: $0.rationale, state: $0.state, sourceURL: $0.sourceURL,
          publishedAt: $1.publishedAt, createdAt: $1.createdAt)
      }
      .fetchAll(db)
    let piecesByID = Dictionary(uniqueKeysWithValues: try ContentPiece.where {
      $0.id.in(findSelections.map(\.contentPieceID))
    }.fetchAll(db).map { ($0.id, $0) })
    var value = Value()
    value.rows = findSelections.map { selection in
      let piece = piecesByID[selection.contentPieceID]
      let role = routing.role(for: selection.contentPieceID)
      let isOffer = OfferPieces.isOffer(role: role, treatment: piece?.emailTreatment)
      return Row(
        selection: selection, isOffer: isOffer,
        isOnToday: todayOfferIDs.contains(selection.contentPieceID))
    }
      .filter { showDismissed || $0.section != .dismissed }
      .sorted {
        if $0.sortDate != $1.sortDate { return $0.sortDate > $1.sortDate }
        let nameOrder = $0.name.localizedCaseInsensitiveCompare($1.name)
        if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
        return $0.id.uuidString < $1.id.uuidString
      }
    return value
  }
}
