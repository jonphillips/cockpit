import Dependencies
import Foundation
import Observation
import Sharing
import SQLiteData

/// Owns the one ordered reading queue shared by Today and Process. It owns source disposition
/// actions, but never lets those actions rewrite Stream membership or Edition state.
@MainActor
@Observable
public final class TodayReadingQueueModel {
  /// Process opens on the queue so the user can choose a piece before entering the Reader.
  public var preferredCompactColumn: CompactNavigationColumn = .sidebar

  public struct Section: Equatable, Identifiable, Sendable {
    public let role: ContentRole
    public let rows: [TodayReadingQueueRequest.Row]

    public var id: ContentRole { role }
    public var firstRowID: ContentPiece.ID? { rows.first?.id }

    public init(role: ContentRole, rows: [TodayReadingQueueRequest.Row]) {
      self.role = role
      self.rows = rows
    }
  }

  public struct LastDisposition: Equatable, Sendable {
    public let batchID: UUID?
    public let contentPieceID: ContentPiece.ID
    public let title: String
    public let disposition: GmailSourceDisposition

    public init(
      batchID: UUID? = nil, contentPieceID: ContentPiece.ID, title: String,
      disposition: GmailSourceDisposition
    ) {
      self.batchID = batchID
      self.contentPieceID = contentPieceID
      self.title = title
      self.disposition = disposition
    }
  }

  @ObservationIgnored @Dependency(\.defaultDatabase) var database
  @ObservationIgnored @Dependency(\.date.now) var now
  @ObservationIgnored @Dependency(\.gmailDispositionClient) var dispositionClient
  @ObservationIgnored @Dependency(\.backgroundTime) var backgroundTime
  @ObservationIgnored @Shared(.opinionRowOrder) public var opinionRowOrder = ContentRole.RowOrder.byNewsletter
  public let dispositionQueue: GmailDispositionQueue
  @ObservationIgnored @CockpitFetch(TodayReadingQueueRequest()) public var content = .init()
  @ObservationIgnored var presentedProcessContentPieceIDs: Set<ContentPiece.ID> = []
  var doneByID: [ContentPiece.ID: ContentRole] = [:]
  var doneTrackingDay: Date?

  public var selectedContentPieceID: ContentPiece.ID?
  public var errorMessage: String?
  public var lastDisposition: LastDisposition? {
    didSet {
      if oldValue?.batchID != lastDisposition?.batchID {
        dispositionQueue.setBatchReference(nil, owner: self)
        if let batchID = lastDisposition?.batchID {
          dispositionQueue.setBatchReference(batchID, owner: self)
        }
      }
    }
  }

  public init(dispositionQueue: GmailDispositionQueue = .shared) {
    self.dispositionQueue = dispositionQueue
    dispositionQueue.registerReloadHandler(owner: self) { [weak self] in await self?.reload() }
  }

  @ObservationIgnored var rowsCache: RowsCache?
  @ObservationIgnored private var sectionsCache: [Section]?
  @ObservationIgnored private var sectionRows: [TodayReadingQueueRequest.Row] = []

  struct RowsCache {
    let identity = UUID()
    let input: [TodayReadingQueueRequest.Row]
    let order: ContentRole.RowOrder
    let hidden: Set<ContentPiece.ID>
    let result: [TodayReadingQueueRequest.Row]
  }

  public var rows: [TodayReadingQueueRequest.Row] {
    let input = content.rows
    let order = opinionRowOrder
    let hidden = dispositionQueue.hiddenContentPieceIDs
    if let cache = rowsCache, cache.input == input, cache.order == order, cache.hidden == hidden {
      return cache.result
    }
    let result = ReadingQueueOrdering.ordered(input, opinionChoice: order).filter { !hidden.contains($0.id) }
    rowsCache = RowsCache(input: input, order: order, hidden: hidden, result: result)
    return result
  }
}

public extension TodayReadingQueueModel {
  func scrollTarget(for role: ContentRole) -> ContentPiece.ID? {
    Self.scrollTarget(for: role, in: sections)
  }

  static func scrollTarget(for role: ContentRole, in sections: [Section]) -> ContentPiece.ID? {
    sections.first { $0.role == role }?.firstRowID
  }
}

extension TodayReadingQueueModel {
  public static func shouldSelectInitialPiece(isCompactWidth: Bool) -> Bool {
    !isCompactWidth
  }

  /// Opens a piece chosen outside Process, such as a Today story. At compact width Process shows
  /// that piece in the Reader rather than the queue it was picked from.
  public func open(_ contentPieceID: ContentPiece.ID) {
    selectedContentPieceID = contentPieceID
    preferredCompactColumn = .detail
  }

  public var selectedRole: ContentRole? {
    Self.selectedRole(for: selectedContentPieceID, in: sections)
  }

  public var doneCount: Int { doneByID.count }

  public var doneRoles: [ContentRole] {
    let rows = self.rows
    let completedRoles = Set(doneByID.values).filter { role in
      !rows.contains { $0.role == role }
    }
    return ContentRole.allCases
      .sorted { $0.sortOrder < $1.sortOrder }
      .filter { completedRoles.contains($0) }
  }

  public var position: (index: Int, total: Int)? {
    let rows = self.rows
    guard let selectedContentPieceID,
      let selectedIndex = rows.firstIndex(where: { $0.id == selectedContentPieceID })
    else { return nil }

    return (
      index: doneByID.count + selectedIndex + 1,
      total: doneByID.count + rows.count
    )
  }

  public static func selectedRole(
    for contentPieceID: ContentPiece.ID?, in sections: [Section]
  ) -> ContentRole? {
    guard let contentPieceID else { return nil }
    return sections.first { section in section.rows.contains { $0.id == contentPieceID } }?.role
  }

  public var sections: [Section] {
    let rows = self.rows
    if let sectionsCache, sectionRows == rows { return sectionsCache }
    let rowsByRole = Dictionary(grouping: rows, by: \.role)
    let result = ContentRole.allCases.sorted { $0.sortOrder < $1.sortOrder }.compactMap { role in
      rowsByRole[role].map { Section(role: role, rows: $0) }
    }
    sectionRows = rows
    sectionsCache = result
    return result
  }

  public func reload() async {
    resetDoneTrackingIfNeeded(at: now)
    do {
      try await $content.load()
      errorMessage = nil
    } catch is CancellationError {
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  /// Internal so deterministic core tests can prove the local-day rollover without waiting on wall
  /// clock time. Production callers reach it through reload and disposition entry points.
  func resetDoneTrackingIfNeeded(at date: Date) {
    let day = Calendar.autoupdatingCurrent.startOfDay(for: date)
    guard doneTrackingDay != day else { return }
    doneTrackingDay = day
    doneByID.removeAll()
  }

  func recordDone(_ row: TodayReadingQueueRequest.Row) {
    doneByID[row.id] = row.role
  }

  var dispositionService: GmailDispositionService {
    let date = now
    return GmailDispositionService(client: dispositionClient, now: { date })
  }
}
