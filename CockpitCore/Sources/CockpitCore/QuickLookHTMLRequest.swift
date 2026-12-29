import Dependencies
import Foundation
import SQLiteData

public struct QuickLookHTMLRequest: Equatable, Sendable {
  public let rawHTML: String
  public let adjustmentStep: Int

  public init(rawHTML: String, adjustmentStep: Int) {
    self.rawHTML = rawHTML
    self.adjustmentStep = adjustmentStep
  }

  /// Reads held material and the same device-local preference used by the Reader. No read-state
  /// or disposition operation occurs here.
  public static func load(for id: ContentPiece.ID) async throws -> Self? {
    @Dependency(\.defaultDatabase) var database
    @Dependency(\.emailZoomPreferenceStore) var preferences
    let store = preferences
    return try await database.read { db in
      guard let row = try ContentPieceReaderRequest(contentPieceID: id).fetch(db).row,
        case let .html(rawHTML) = readerBodyPresentation(for: row)
      else { return nil }
      let key = try GmailSeriesKey.seriesKey(forContentPieceID: id, in: db)
      return Self(rawHTML: rawHTML, adjustmentStep: key.flatMap(store.adjustmentStep(for:)) ?? 0)
    }
  }
}
