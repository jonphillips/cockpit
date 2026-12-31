import Dependencies
import Foundation
import Observation
import SQLiteData

@MainActor
@Observable
public final class ContentPieceListModel {
  public enum Destination: String, CaseIterable, Sendable {
    case all = "All"
    case later = "Later"
    case library = "Library"
  }

  @ObservationIgnored @Dependency(\.defaultDatabase) private var database
  @ObservationIgnored @Dependency(\.date.now) private var now
  @ObservationIgnored @CockpitFetch(ContentPieceListRequest()) public var content = .init()
  public var destination = Destination.all
  /// Later and Library are browse destinations; their list is the useful compact-width column.
  public var preferredCompactColumn: CompactNavigationColumn = .sidebar
  public var errorMessage: String?
  public var browser: BrowserModel?

  public init() {}

  /// Browse opens with nothing loaded, and comes from no mail.
  public func browseButtonTapped() {
    browser = BrowserModel(url: nil, excludesPassageFromExport: false)
  }

  public var rows: [ContentPieceListRequest.Row] {
    content.rows.filter {
      switch destination {
      case .all: true
      case .later: $0.laterAddedAt != nil
      case .library: $0.libraryAddedAt != nil
      }
    }
  }

  public func laterButtonTapped(_ row: ContentPieceListRequest.Row) async {
    let date = now
    do {
      try await database.write { db in
        if row.laterAddedAt == nil {
          try DestinationOperations.saveForLater(row.id, at: date, in: db)
        } else {
          try DestinationOperations.removeFromLater(row.id, in: db)
        }
      }
    } catch is CancellationError {
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  public func libraryButtonTapped(_ row: ContentPieceListRequest.Row) async {
    let date = now
    do {
      try await database.write { db in
        if row.libraryAddedAt == nil {
          try DestinationOperations.addToLibrary(row.id, at: date, in: db)
        } else {
          try DestinationOperations.removeFromLibrary(row.id, in: db)
        }
      }
    } catch is CancellationError {
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  /// Later and Library are explicit memberships, so their browse surfaces must provide an equally
  /// explicit way back out. The list's swipe action calls this rather than inferring a toggle.
  public func removeFromCurrentDestination(_ row: ContentPieceListRequest.Row) async {
    let currentDestination = destination
    do {
      try await database.write { db in
        switch currentDestination {
        case .all:
          return
        case .later:
          try DestinationOperations.removeFromLater(row.id, in: db)
        case .library:
          try DestinationOperations.removeFromLibrary(row.id, in: db)
        }
      }
    } catch is CancellationError {
    } catch {
      errorMessage = error.localizedDescription
    }
  }
}
