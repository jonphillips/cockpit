import Foundation
import SQLiteData

extension FeedIngestor {
  static func updateSourceFields(
    of existing: ContentPiece, kind: ContentKind, title: String, creator: String?, publisher: String,
    publishedAt: Date?, canonicalURL: String?, completeness: BodyCompleteness?, in db: Database
  ) throws {
    let id = existing.id
    // A poll owns only these source fields. Avoid touching the row at all for an unchanged story.
    if existing.kind != kind {
      try ContentPiece.find(id).update { $0.kind = #bind(kind) }.execute(db)
    }
    if existing.title != title {
      try ContentPiece.find(id).update { $0.title = #bind(title) }.execute(db)
    }
    if existing.creator != creator {
      try ContentPiece.find(id).update { $0.creator = #bind(creator) }.execute(db)
    }
    if existing.publisher != publisher {
      try ContentPiece.find(id).update { $0.publisher = #bind(publisher) }.execute(db)
    }
    if !isSameStoredDate(existing.publishedAt, publishedAt) {
      try ContentPiece.find(id).update { $0.publishedAt = #bind(publishedAt) }.execute(db)
    }
    if existing.canonicalURL != canonicalURL {
      try ContentPiece.find(id).update { $0.canonicalURL = #bind(canonicalURL) }.execute(db)
    }
    if existing.bodyCompleteness != completeness {
      try ContentPiece.find(id).update { $0.bodyCompleteness = #bind(completeness) }.execute(db)
    }
  }

  /// The database keeps dates to the millisecond, so a finer feed date never equals its stored copy.
  private static func isSameStoredDate(_ stored: Date?, _ parsed: Date?) -> Bool {
    guard let stored, let parsed else { return stored == parsed }
    return abs(stored.timeIntervalSince(parsed)) < 0.001
  }
}
