import Foundation
import SQLiteData

/// Keeping a web page: an article piece under the URL's derived identity (ADR-0001 D3), a `web`
/// Artifact recording the capture, its readable text, and Library membership. It is never judged.
public enum KeptPageOperations {
  public enum Failure: LocalizedError, Equatable {
    case notAWebPage, unreadable

    public var errorDescription: String? {
      switch self {
      case .notAWebPage: "Open a web page first."
      case .unreadable: "Couldn't read this page. Try again once it has loaded."
      }
    }
  }

  /// The same identity a feed derives for this address, so both converge on one piece.
  public static func pieceID(for url: URL) -> ContentPiece.ID {
    ContentIdentity.derive(for: ContentIdentityInput(canonicalURL: url, title: "", publisher: ""))
  }

  public static func isWebPage(_ url: URL?) -> Bool {
    guard let url, let scheme = url.scheme?.lowercased() else { return false }
    return (scheme == "http" || scheme == "https") && url.host()?.isEmpty == false
  }

  /// Where a note made on this page came from. It links to a piece only when Cockpit already holds one.
  public static func noteSource(
    url: URL, title: String, excludesPassageFromExport: Bool, in db: Database
  ) throws -> NoteSource {
    let id = pieceID(for: url)
    return NoteSource(
      contentPieceID: try ContentPiece.find(id).fetchOne(db)?.id,
      title: displayTitle(title, url: url), publisher: publisher(of: url),
      // The page's own address: its fragment can be where the passage is.
      url: url.absoluteString, excludesPassageFromExport: excludesPassageFromExport)
  }

  @discardableResult
  public static func keep(
    url: URL, title: String, html: String?, artifactID: UUID, at date: Date, in db: Database
  ) throws -> ContentPiece.ID {
    guard isWebPage(url), let address = ContentIdentity.normalizedURLString(url) else { throw Failure.notAWebPage }
    guard let text = HTMLText.normalizedText(from: html) else { throw Failure.unreadable }
    let id = pieceID(for: url)
    let existing = try ContentPiece.find(id).fetchOne(db)
    if existing == nil {
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(
          id: id, kind: .article, title: displayTitle(title, url: url), publisher: publisher(of: url),
          canonicalURL: address, createdAt: date))
      }.execute(db)
    } else if existing?.canonicalURL == nil {
      try ContentPiece.find(id).update { $0.canonicalURL = #bind(address) }.execute(db)
    }
    let isFuller = try storeIfFuller(text, html: html, for: id, completeness: existing?.bodyCompleteness, in: db)
    try recordCapture(
      of: id, address: address, html: html, replacing: isFuller, artifactID: artifactID, at: date, in: db)
    try DestinationOperations.addToLibrary(id, at: date, in: db)
    return id
  }

  /// Whether a Stream's later version of this piece must leave the held text alone. A page Jon kept
  /// is never shortened. A capture is recorded only on the device that made it, so a Library piece's
  /// text also never drops to a less complete version on any device.
  static func protectsHeldText(
    for id: ContentPiece.ID, against text: String?, completeness: BodyCompleteness?,
    held: BodyCompleteness?, in db: Database
  ) throws -> Bool {
    guard let heldText = try NormalizedTextOperations.text(for: id, in: db) else { return false }
    let isLessComplete = rank(completeness) < rank(held)
    let captures = try Artifact.where { $0.contentPieceID.eq(id) && $0.transport.eq(StreamTransport.web) }
    if try captures.fetchCount(db) > 0 { return isLessComplete || (text?.count ?? 0) < heldText.count }
    return try isLessComplete && LibraryMembership.find(id).fetchOne(db) != nil
  }

  /// A shorter or less complete capture never replaces text already held.
  private static func storeIfFuller(
    _ text: String, html: String?, for id: ContentPiece.ID, completeness held: BodyCompleteness?, in db: Database
  ) throws -> Bool {
    let heldText = try NormalizedTextOperations.text(for: id, in: db)
    let captured = BodyCompletenessDetector.detect(bodyHTML: html, descriptionHTML: nil)
    let isFuller = heldText.map { text.count > $0.count && rank(captured) >= rank(held) } ?? true
    if isFuller { try NormalizedTextOperations.store(text, for: id, in: db) }
    // The Reader shows text only once its completeness is known.
    if isFuller || held == nil {
      let completeness = isFuller ? captured : BodyCompletenessDetector.detect(normalizedText: heldText)
      try ContentPiece.find(id).update { $0.bodyCompleteness = #bind(completeness) }.execute(db)
    }
    return isFuller
  }

  /// One capture per piece, holding the fullest page seen.
  private static func recordCapture(
    of id: ContentPiece.ID, address: String, html: String?, replacing: Bool, artifactID: UUID, at date: Date,
    in db: Database
  ) throws {
    let capture = try Artifact.where { $0.contentPieceID.eq(id) && $0.transport.eq(StreamTransport.web) }
      .fetchOne(db)
    guard let capture else {
      try Artifact.insert {
        Artifact.Draft(Artifact(
          id: artifactID, transport: .web, providerID: address, canonicalURL: address, acquiredAt: date,
          rawSourceText: html, contentPieceID: id))
      }.execute(db)
      return
    }
    // `acquiredAt` stays the first keep, which decides whether the capture or a source came first.
    guard replacing else { return }
    try Artifact.find(capture.id).update { $0.rawSourceText = #bind(html) }.execute(db)
  }

  private static func rank(_ completeness: BodyCompleteness?) -> Int {
    switch completeness {
    case .full: 2
    case .truncated: 1
    case .teaser, nil: 0
    }
  }

  static func publisher(of url: URL) -> String {
    let host = url.host()?.lowercased() ?? ""
    return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
  }

  private static func displayTitle(_ title: String, url: URL) -> String {
    title.trimmedNonEmpty ?? publisher(of: url)
  }
}
