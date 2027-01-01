import Foundation
import SQLiteData

extension KeptPageOperations {
  /// What the held text measures against a new capture. With a capture held, its article's length, so text
  /// that was longer only because of site furniture can't block a better copy.
  static func heldLength(of heldText: String?, for id: ContentPiece.ID, in db: Database) throws -> Int {
    guard let heldText else { return 0 }
    guard let capture = try Artifact.where({ $0.contentPieceID.eq(id) && $0.transport.eq(StreamTransport.web) })
      .fetchOne(db), let html = capture.rawSourceText,
      let article = try ContentPiece.find(id).fetchOne(db).flatMap({ piece in
        KeptPageArticle.extract(
          html: html, address: piece.canonicalURL.flatMap(URL.init(string:)), title: piece.title)
      })
    else { return heldText.count }
    // Only text taken from this capture is measured by its article; a Stream's fuller text stands as it is.
    guard heldText == article.text || heldText == HTMLText.normalizedText(from: html) else { return heldText.count }
    return article.text.count
  }

  static func rank(_ completeness: BodyCompleteness?) -> Int {
    switch completeness {
    case .full: 2
    case .truncated: 1
    case .teaser, nil: 0
    }
  }
}
