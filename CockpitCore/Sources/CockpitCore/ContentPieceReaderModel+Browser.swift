import Foundation

extension ContentPieceReaderModel {
  /// The source of a note made from this Reader. The export flag is fixed when the note is made, so a
  /// piece that hasn't loaded counts as private.
  public var noteSource: NoteSource {
    row.map(NoteSource.init(row:))
      ?? NoteSource(contentPieceID: contentPieceID, excludesPassageFromExport: true)
  }

  /// Opens a web link in Cockpit's browser. Returns the URL when the system should open it instead.
  public func openLink(_ url: URL) -> URL? {
    guard case let .browser(url) = LinkRoute(url: url) else { return url }
    browser = BrowserModel(url: url, excludesPassageFromExport: noteSource.excludesPassageFromExport)
    return nil
  }
}
