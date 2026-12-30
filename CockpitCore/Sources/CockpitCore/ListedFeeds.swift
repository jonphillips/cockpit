import Foundation
import Observation
import Dependencies
import SQLiteData

public enum ListedMark: String, Codable, QueryBindable, Sendable {
  case opened, dismissed
}

@Table("listedPieceMarks")
public struct ListedPieceMark: Equatable, Identifiable, Sendable {
  public let id: UUID
  public let contentPieceID: ContentPiece.ID
  public let mark: ListedMark
  public var markedAt: Date?

  public static func id(for piece: UUID, mark: ListedMark) -> UUID {
    ContentIdentity.uuidV5(namespace: ContentIdentity.cockpitNamespace,
      name: "listedPieceMarks:" + piece.uuidString.lowercased() + ":" + mark.rawValue)
  }

  public init(contentPieceID: UUID, mark: ListedMark, markedAt: Date?) {
    self.id = Self.id(for: contentPieceID, mark: mark)
    self.contentPieceID = contentPieceID
    self.mark = mark
    self.markedAt = markedAt
  }
}

public enum ListedFeedPolicy {
  public static let window = DateComponents(day: 7)
}

public enum ListedFeeds {
  public static func contentPieceIDs(in db: Database) throws -> Set<ContentPiece.ID> {
    let listedStreamIDs = Set(try Stream.where { $0.handling.eq(StreamHandling.listed) }
      .select(\.id).fetchAll(db))
    guard !listedStreamIDs.isEmpty else { return [] }
    let optionalStreamIDs = listedStreamIDs.map(Optional.some)
    return Set(try Artifact.where { $0.streamID.in(optionalStreamIDs) }
      .select(\.contentPieceID).fetchAll(db).compactMap { $0 })
  }
}

public struct ListedFeedsRequest: CockpitFetchKeyRequest {
  @Selection
  public struct Source: Equatable, Identifiable, Sendable {
    public let id: Stream.ID
    public let name: String
    public let publisher: String
    public var newCount: Int
  }

  public struct Value: Equatable, Sendable {
    public var sources: [Source] = []
    public var items: [Item] = []
    public var totalNewCount = 0
    public var showsPublisherLabel = false
    public var hasListedStreams = false
    public init() {}
  }

  public var now: Date
  public var calendar: Calendar

  public init(now: Date = .now, calendar: Calendar = .current) {
    self.now = now
    self.calendar = calendar
  }

  public func fetch(_ db: Database) throws -> Value {
    // Paused Listed streams still mean the reader has a Listed stream configured.
    let hasListedStreams = try Stream.where { $0.handling.eq(StreamHandling.listed) }
      .fetchCount(db) > 0
    var result = Value()
    result.hasListedStreams = hasListedStreams
    let streams = try orderedListedStreams(in: db)
    let streamByID = Dictionary(uniqueKeysWithValues: streams.map { ($0.id, $0) })
    let streamOrder = Dictionary(uniqueKeysWithValues: streams.enumerated().map { ($1.id, $0) })
    guard !streams.isEmpty else { return result }
    let optionalStreamIDs = streams.map { Optional($0.id) }
    let listedArtifacts = try Artifact.where { $0.streamID.in(optionalStreamIDs) }
      .fetchAll(db).filter { $0.contentPieceID != nil && $0.streamID.flatMap { streamByID[$0] } != nil }
    let artifactsByPiece = Dictionary(grouping: listedArtifacts, by: { $0.contentPieceID! })
    guard !artifactsByPiece.isEmpty else {
      result.sources = streams.map { Source(id: $0.id, name: $0.name, publisher: $0.publisher, newCount: 0) }
      result.showsPublisherLabel = Set(result.sources.map(\.publisher)).count > 1
      return result
    }
    let pieceIDs = Set(artifactsByPiece.keys)
    let pieces = Dictionary(uniqueKeysWithValues: try ContentPiece.where { $0.id.in(pieceIDs) }
      .fetchAll(db).map { ($0.id, $0) })
    let states = Dictionary(grouping: try ListedPieceMark.where { $0.contentPieceID.in(pieceIDs) }
      .fetchAll(db), by: \.contentPieceID)
    let cutoff = calendar.date(
      byAdding: .day, value: -(ListedFeedPolicy.window.day ?? 7), to: now
    ) ?? now.addingTimeInterval(-7 * 86_400)
    var itemsByStream: [Stream.ID: [Item]] = [:]

    for (pieceID, artifacts) in artifactsByPiece {
      guard let piece = pieces[pieceID] else { continue }
      let listedDate = piece.publishedAt ?? artifacts.map(\.acquiredAt).min()!
      guard listedDate >= cutoff else { continue }
      let state = states[pieceID] ?? []
      guard !state.contains(where: { $0.mark == .dismissed && $0.markedAt != nil }) else { continue }
      let orderedArtifacts = artifacts.sorted {
        let l = (streamOrder[$0.streamID!]!, $0.acquiredAt, $0.id.uuidString)
        let r = (streamOrder[$1.streamID!]!, $1.acquiredAt, $1.id.uuidString)
        return l < r
      }
      guard let artifact = orderedArtifacts.first, let streamID = artifact.streamID,
        let stream = streamByID[streamID]
      else { continue }
      let streamIDs = orderedStreamIDs(for: orderedArtifacts)
      let plainDescription = (HTMLText.normalizedText(from: artifact.rawSourceText) ?? "")
        .components(separatedBy: .newlines).joined(separator: " ")
      let item = Item(
        id: pieceID, title: piece.title, creator: piece.creator, canonicalURL: piece.canonicalURL,
        listedDate: listedDate, streamID: streamID, streamName: stream.name,
        isOpened: state.contains { $0.mark == .opened && $0.markedAt != nil }, description: plainDescription, streamIDs: streamIDs)
      itemsByStream[streamID, default: []].append(item)
    }

    result.items = itemsByStream.values.flatMap { $0 }.sorted {
      if $0.listedDate != $1.listedDate { return $0.listedDate > $1.listedDate }
      return $0.id.uuidString < $1.id.uuidString
    }
    result.sources = streams.map { stream in
      let count = itemsByStream[stream.id, default: []].filter { !$0.isOpened }.count
      return Source(id: stream.id, name: stream.name, publisher: stream.publisher, newCount: count)
    }
    result.totalNewCount = result.items.filter { !$0.isOpened }.count
    result.showsPublisherLabel = Set(result.sources.map(\.publisher)).count > 1
    return result
  }

  private func orderedListedStreams(in db: Database) throws -> [Stream] {
    let areaNames = Dictionary(uniqueKeysWithValues: try InterestArea.all.fetchAll(db).map { ($0.id, $0.name) })
    return try Stream.where { $0.followState.eq(StreamFollowState.active) }
      .fetchAll(db)
      .filter { $0.handling == .listed && $0.transport != .gmail }
      .sorted {
        let left = (areaNames[$0.interestAreaID ?? UUID()] ?? "", $0.name, $0.id.uuidString)
        let right = (areaNames[$1.interestAreaID ?? UUID()] ?? "", $1.name, $1.id.uuidString)
        return left < right
      }
  }

  private func orderedStreamIDs(for artifacts: [Artifact]) -> [Stream.ID] {
    artifacts.compactMap(\.streamID).reduce(into: []) { ids, id in
      if !ids.contains(id) { ids.append(id) }
    }
  }
}

@Observable
@MainActor
public final class ListedFeedsModel {
  /// Feeds' detail is the story list; showing its filter sidebar alone would leave the screen empty.
  public var preferredCompactColumn: CompactNavigationColumn = .detail

  @ObservationIgnored @CockpitFetch public var content = ListedFeedsRequest.Value()
  @ObservationIgnored private var lastDismissedIDs: Set<ContentPiece.ID> = []
  @ObservationIgnored private let database: any DatabaseWriter
  @ObservationIgnored private let now: () -> Date

  public init(database: (any DatabaseWriter)? = nil, now: @escaping () -> Date = Date.init) {
    @Dependency(\.defaultDatabase) var defaultDatabase
    self.database = database ?? defaultDatabase
    self.now = now
    _content = CockpitFetch(wrappedValue: .init(), ListedFeedsRequest(now: now()), database: self.database)
  }

  public var sources: [ListedFeedsRequest.Source] { content.sources }
  public var items: [ListedFeedsRequest.Item] { content.items }
  public var totalNewCount: Int { content.totalNewCount }
  public var showsPublisherLabel: Bool { content.showsPublisherLabel }
  public var hasListedStreams: Bool { content.hasListedStreams }

  public func reload() async throws {
    try await $content.load(ListedFeedsRequest(now: now()), database: database)
  }

  public func recordOpened(id: ContentPiece.ID) async throws {
    try await setState(id: id, open: true, dismiss: false)
  }

  public func saveForLater(id: ContentPiece.ID) async throws {
    let date = now()
    try await database.write { db in
      try DestinationOperations.saveForLater(id, at: date, in: db)
    }
  }

  public func addToLibrary(id: ContentPiece.ID) async throws {
    let date = now()
    try await database.write { db in
      try DestinationOperations.addToLibrary(id, at: date, in: db)
    }
  }

  public func dismiss(id: ContentPiece.ID) async throws {
    try await dismiss(ids: [id])
  }

  public func dismissAll(streamID: Stream.ID? = nil) async throws {
    let ids = Set(content.items.filter { item in
      guard let streamID else { return true }
      return item.streamIDs.contains(streamID)
    }.map(\.id))
    try await dismiss(ids: ids)
  }

  public func undo() async throws {
    let ids = lastDismissedIDs
    guard !ids.isEmpty else { return }
    try await database.write { db in
      for id in ids {
        try ListedPieceMark.find(ListedPieceMark.id(for: id, mark: .dismissed))
          .update { $0.markedAt = #bind(nil as Date?) }.execute(db)
      }
    }
    lastDismissedIDs = []
  }

  private func dismiss(ids: Set<ContentPiece.ID>) async throws {
    let stamp = now()
    let changed = try await database.write { db -> Set<ContentPiece.ID> in
      var changed: Set<ContentPiece.ID> = []
      for id in ids {
        let markID = ListedPieceMark.id(for: id, mark: .dismissed)
        if try ListedPieceMark.find(markID).fetchOne(db)?.markedAt != nil { continue }
        try ListedPieceMark.upsert {
          ListedPieceMark.Draft(ListedPieceMark(contentPieceID: id, mark: .dismissed, markedAt: stamp))
        }.execute(db)
        changed.insert(id)
      }
      return changed
    }
    if !changed.isEmpty { lastDismissedIDs = changed }
  }

  private func setState(id: ContentPiece.ID, open: Bool, dismiss: Bool) async throws {
    let stamp = now()
    try await database.write { db in
      let mark: ListedMark = open ? .opened : .dismissed
      let markID = ListedPieceMark.id(for: id, mark: mark)
      guard try ListedPieceMark.find(markID).fetchOne(db)?.markedAt == nil else { return }
      try ListedPieceMark.upsert {
        ListedPieceMark.Draft(ListedPieceMark(contentPieceID: id, mark: mark, markedAt: stamp))
      }.execute(db)
    }
  }
}
