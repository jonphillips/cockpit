import Dependencies
import Foundation
import Observation
import SQLiteData

/// The Notes tab: every note beside the Reader. Selection is by note ID, so a search that hides the
/// selected note leaves it selected, and only deleting it clears it.
@MainActor
@Observable
public final class NotesTabModel {
  /// What the detail column shows for the selected note.
  public enum Detail: Equatable, Sendable {
    /// This device holds the note's piece, so the Reader opens on it.
    case piece(ContentPiece.ID)
    /// The piece isn't here (or the note never had one): the note stands on its own.
    case note(Note)
  }

  @ObservationIgnored @Dependency(\.defaultDatabase) private var database
  public let notes: NotesModel
  public private(set) var selection: Note.ID?
  public private(set) var detail: Detail?
  /// Compact widths start on the list, as Later and Library do.
  public var preferredCompactColumn: CompactNavigationColumn = .sidebar
  public var browser: BrowserModel?

  public init(notes: NotesModel = NotesModel()) {
    self.notes = notes
  }

  public func select(_ id: Note.ID?) async {
    selection = id
    await refreshSelection()
    // Only a choice moves a compact screen to the detail; a refresh never does.
    if selection != nil, detail != nil { preferredCompactColumn = .detail }
  }

  /// Re-reads the selected note, so an edit shows and a deletion made anywhere, the Reader's own notes
  /// sheet included, clears the selection. A search never does: this reads by ID, not the list.
  public func refreshSelection() async {
    guard let id = selection else {
      detail = nil
      preferredCompactColumn = .sidebar
      return
    }
    do {
      let resolved = try await database.read { db -> Detail? in
        guard let note = try Note.find(id).fetchOne(db) else { return nil }
        if note.linkURL != nil { return .note(note) }
        if let pieceID = note.contentPieceID,
          try ContentPiece.find(pieceID).fetchOne(db) != nil {
          return .piece(pieceID)
        }
        return .note(note)
      }
      // A second tap may have landed while this read was out.
      guard selection == id else { return }
      guard let resolved else {
        selection = nil
        detail = nil
        preferredCompactColumn = .sidebar
        return
      }
      if detail != resolved { detail = resolved }
    } catch is CancellationError {
    } catch {
      notes.errorMessage = error.localizedDescription
    }
  }

  public func delete(_ id: Note.ID) async {
    await notes.delete(id)
    if selection == id, notes.errorMessage == nil { await select(nil) }
  }

  /// Browse opens with nothing loaded, and comes from no mail.
  public func browseButtonTapped() {
    browser = BrowserModel(url: nil, excludesPassageFromExport: false)
  }

  /// Open Page carries the note's export flag into the session, so browsing on from it can't leak
  /// what the note withheld.
  public func openPageTapped(_ note: Note) {
    guard let url = Self.webAddress(note.sourceURL) else { return }
    browser = BrowserModel(url: url, excludesPassageFromExport: note.excludesPassageFromExport)
  }

  public func openLinkTapped(_ note: Note) {
    guard let url = Self.webAddress(note.linkURL) else { return }
    browser = BrowserModel(url: url, excludesPassageFromExport: note.excludesPassageFromExport)
  }

  public static func webAddress(_ string: String?) -> URL? {
    guard let string, let url = URL(string: string.trimmingCharacters(in: .whitespacesAndNewlines)),
      let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", url.host != nil
    else { return nil }
    return url
  }
}
