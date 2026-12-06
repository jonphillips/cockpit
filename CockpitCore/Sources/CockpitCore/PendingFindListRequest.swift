import Foundation
import SQLiteData

public struct PendingFindListRequest: FetchKeyRequest {
  @Selection
  struct SelectedFind: Equatable, Identifiable, Sendable {
    let id: PendingFind.ID
    let contentPieceID: ContentPiece.ID
    let title: String
    let publisher: String
    let kind: String
    let name: String
    let descriptor: String
    let rationale: String
    let state: PendingFindState
    let sourceURL: String?
    let publishedAt: Date?
    let createdAt: Date
    let emailTreatment: EmailTreatment?
  }

  public struct Row: Equatable, Identifiable, Sendable {
    public let id: PendingFind.ID
    public let contentPieceID: ContentPiece.ID
    public let title: String
    public let sourceLabel: String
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

    fileprivate init(selection: SelectedFind, sourceLabel: String, isOffer: Bool, isOnToday: Bool) {
      id = selection.id
      contentPieceID = selection.contentPieceID
      title = selection.title
      self.sourceLabel = sourceLabel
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
          id: $0.id, contentPieceID: $0.contentPieceID, title: $1.title, publisher: $1.publisher,
          kind: $0.kind, name: $0.name,
          descriptor: $0.descriptor, rationale: $0.rationale, state: $0.state, sourceURL: $0.sourceURL,
          publishedAt: $1.publishedAt, createdAt: $1.createdAt, emailTreatment: $1.emailTreatment)
      }
      .fetchAll(db)
    let streamIDsByContentPieceID = try streamIDs(for: findSelections.map(\.contentPieceID), in: db)
    let streamsByID = Dictionary(uniqueKeysWithValues: try Stream.all.fetchAll(db).map { ($0.id, $0) })
    var value = Value()
    value.rows = findSelections.map { selection in
      let role = routing.role(for: selection.contentPieceID)
      let isOffer = OfferPieces.isOffer(role: role, treatment: selection.emailTreatment)
      return Row(
        selection: selection,
        sourceLabel: ContentPieceSourceLabel.make(
          publisher: selection.publisher,
          streamName: ContentPieceSourceLabel.followedStream(
            streamIDs: streamIDsByContentPieceID[selection.contentPieceID] ?? [],
            streamsByID: streamsByID)?.name),
        isOffer: isOffer,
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

extension PendingFindListRequest {
  /// Only the Stream IDs of the listed Finds' artifacts, so this live request never loads message bodies.
  private func streamIDs(
    for contentPieceIDs: [ContentPiece.ID], in db: Database
  ) throws -> [ContentPiece.ID: [Stream.ID]] {
    guard !contentPieceIDs.isEmpty else { return [:] }
    let optionalIDs: [ContentPiece.ID?] = Array(Set(contentPieceIDs))
    let pairs = try Artifact
      .where { $0.contentPieceID.in(optionalIDs) }
      .select { ($0.contentPieceID, $0.streamID) }
      .fetchAll(db)
    var result: [ContentPiece.ID: [Stream.ID]] = [:]
    for (contentPieceID, streamID) in pairs {
      guard let contentPieceID, let streamID else { continue }
      result[contentPieceID, default: []].append(streamID)
    }
    return result
  }
}
