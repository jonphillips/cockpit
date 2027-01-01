import Foundation
import SQLiteData

extension KeptPageOperations {
  /// Whether a new capture's text says more than what is held. Text taken from a capture is compared article with
  /// article, so site furniture around a signed-out preview neither blocks the article nor replaces it.
  static func isLonger(
    _ text: String, hasArticle: Bool, than heldText: String, for id: ContentPiece.ID, in db: Database
  ) throws -> Bool {
    guard let html = try Artifact.where({ $0.contentPieceID.eq(id) && $0.transport.eq(StreamTransport.web) })
      .fetchOne(db)?.rawSourceText, let piece = try ContentPiece.find(id).fetchOne(db)
    else { return text.count > heldText.count }
    let held = KeptPageArticle.extract(
      html: html, address: piece.canonicalURL.flatMap(URL.init(string:)), title: piece.title)
    // A Stream's fuller text stands as it is.
    guard heldText == held?.text || heldText == HTMLText.normalizedText(from: html) else {
      return text.count > heldText.count
    }
    return switch (held, hasArticle) {
    case (nil, true): true
    case (.some, false): false
    case let (held?, true): text.count > held.text.count
    case (nil, false): text.count > heldText.count
    }
  }

  static func rank(_ completeness: BodyCompleteness?) -> Int {
    switch completeness {
    case .full: 2
    case .truncated: 1
    case .teaser, nil: 0
    }
  }
}
