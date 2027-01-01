import Foundation
import SQLiteData

/// The ContentPiece-shaped projection used by the single Reader outside an Edition. Edition adds
/// rationale and resolution state as an optional context layer; the substance lives here.
public struct ContentPieceReaderRequest: CockpitFetchKeyRequest {
  @Selection
  struct BaseRow: Equatable, Identifiable, Sendable {
    let id: ContentPiece.ID
    let kind: ContentKind
    let title: String
    let creator: String?
    let publisher: String
    let publishedAt: Date?
    let createdAt: Date
    let summary: String?
    let canonicalURL: String?
    let isSubstantivePrimary: Bool?
    let bodyCompleteness: BodyCompleteness?
    let emailTreatment: EmailTreatment?
    let localNormalizedText: String?
    let localAvailabilityMode: LocalAvailabilityMode?
    let offlineExpiresAt: Date?
    let laterAddedAt: Date?
    let libraryAddedAt: Date?
  }

  @Selection
  public struct Row: Equatable, Identifiable, Sendable {
    public let id: ContentPiece.ID
    public let kind: ContentKind
    public let title: String
    public let creator: String?
    public let publisher: String
    public let receivedAt: Date
    public let summary: String?
    public let canonicalURL: String?
    public let isSubstantivePrimary: Bool?
    public let bodyCompleteness: BodyCompleteness?
    public let emailTreatment: EmailTreatment?
    public let isUnread: Bool
    /// Notes made here, and a browser opened from here, keep their passages out of the chat export.
    let mayBePrivatePage: Bool
    /// The newest non-empty original source body held by an Artifact. This is intentionally
    /// device-local and is only presented as HTML for email ContentPieces.
    public let rawSourceText: String?
    /// A kept page's captured HTML. Nil for mail, and with no capture on this device (captures don't sync).
    let capturedHTML: String?
    /// Device-local readable substance. Completeness syncs with the ContentPiece, but this text
    /// deliberately does not, so the Reader must never infer its presence from completeness.
    public let localNormalizedText: String?
    public let localAvailabilityMode: LocalAvailabilityMode?
    public let offlineExpiresAt: Date?
    public let laterAddedAt: Date?
    public let libraryAddedAt: Date?

    init(base: BaseRow, rawSourceText: String?, capturedHTML: String? = nil, receivedAt: Date, isUnread: Bool, mayBePrivatePage: Bool) {
      id = base.id
      kind = base.kind
      title = base.title
      creator = base.creator
      publisher = base.publisher
      self.receivedAt = receivedAt
      summary = base.summary
      canonicalURL = base.canonicalURL
      isSubstantivePrimary = base.isSubstantivePrimary
      bodyCompleteness = base.bodyCompleteness
      emailTreatment = base.emailTreatment
      self.isUnread = isUnread
      self.mayBePrivatePage = mayBePrivatePage
      self.rawSourceText = rawSourceText
      self.capturedHTML = capturedHTML
      localNormalizedText = base.localNormalizedText
      localAvailabilityMode = base.localAvailabilityMode
      offlineExpiresAt = base.offlineExpiresAt
      laterAddedAt = base.laterAddedAt
      libraryAddedAt = base.libraryAddedAt
    }
  }

  public struct Value: Equatable, Sendable {
    public var row: Row?
    public init() {}
  }

  public let contentPieceID: ContentPiece.ID

  public init(contentPieceID: ContentPiece.ID) {
    self.contentPieceID = contentPieceID
  }

  public func fetch(_ db: Database) throws -> Value {
    var value = Value()
    let base = try ContentPiece
      .where { $0.id.eq(contentPieceID) }
      .leftJoin(LaterMembership.all) { $0.id.eq($1.contentPieceID) }
      .leftJoin(LibraryMembership.all) { $0.id.eq($2.contentPieceID) }
      .leftJoin(LocalNormalizedText.all) { $0.id.eq($3.contentPieceID) }
      .leftJoin(LocalAvailability.all) { $0.id.eq($4.contentPieceID) }
      .select {
        BaseRow.Columns(
          id: $0.id, kind: $0.kind, title: $0.title, creator: $0.creator, publisher: $0.publisher,
          publishedAt: $0.publishedAt, createdAt: $0.createdAt,
          summary: $0.summary,
          canonicalURL: $0.canonicalURL, isSubstantivePrimary: $0.isSubstantivePrimary,
          bodyCompleteness: $0.bodyCompleteness, emailTreatment: $0.emailTreatment,
          localNormalizedText: $3.normalizedText,
          localAvailabilityMode: $4.mode, offlineExpiresAt: $4.expiresAt,
          laterAddedAt: $1.addedAt,
          libraryAddedAt: $2.addedAt)
      }
      .fetchOne(db)
    guard let base else { return value }

    let artifacts = try Artifact
      .where { $0.contentPieceID.eq(contentPieceID) }
      .order { $0.acquiredAt.desc() }
      .fetchAll(db)
    let rawSourceText = artifacts
      .compactMap(\.rawSourceText)
      .first
    let receivedAt = ReceivedDate.resolve(
      publishedAt: base.publishedAt,
      artifactAcquiredAt: artifacts.map(\.acquiredAt).max(),
      createdAt: base.createdAt
    )
    // Only the capture: the Reader's first fetch is synchronous, so parsing a page here would block it.
    let capturedHTML = base.kind == .email ? nil : artifacts.first { $0.transport == .web }?.rawSourceText
    value.row = Row(
      base: base, rawSourceText: rawSourceText, capturedHTML: capturedHTML, receivedAt: receivedAt,
      isUnread: artifacts.contains { $0.transport == .gmail && $0.providerIsUnread == true },
      mayBePrivatePage: try KeptPageOperations.mayBePrivatePage(
        contentPieceID, kind: base.kind, artifacts: artifacts, in: db))
    return value
  }
}

public enum OfflineAvailabilityPresentation: Equatable, Sendable {
  case ordinaryCache
  case offlineUntil(Date)
  case keptOffline
  case expired(Date)

  public var isActivePromise: Bool {
    switch self {
    case .offlineUntil, .keptOffline: true
    case .ordinaryCache, .expired: false
    }
  }
}

/// A status derived from local state only. An expired row is deliberately treated as ordinary
/// cache even before the eviction pass gets a chance to clear its redundant payload reference.
public func offlineAvailabilityPresentation(
  for row: ContentPieceReaderRequest.Row?, at date: Date
) -> OfflineAvailabilityPresentation {
  guard let row else { return .ordinaryCache }
  switch row.localAvailabilityMode {
  case .pinned:
    return .keptOffline
  case .until:
    guard let expiresAt = row.offlineExpiresAt else { return .ordinaryCache }
    return expiresAt > date ? .offlineUntil(expiresAt) : .expired(expiresAt)
  case .cache, .none:
    return .ordinaryCache
  }
}

public enum ReaderBodyPresentation: Equatable, Sendable {
  case html(rawHTML: String)
  /// A kept page whose article is still being read out of its capture.
  case preparing
  case inline(text: String, isTruncated: Bool)
  case compactPreview
  case preview
  case unavailable
}

/// Produces the Reader's custody-honest body state. `bodyCompleteness` says what the source
/// supplied; only `localNormalizedText` says whether this device may render it. A digest remains
/// a compact preview even when it happens to carry text.
public func readerBodyPresentation(
  for row: ContentPieceReaderRequest.Row?, keptPage: KeptPageBody = .none
) -> ReaderBodyPresentation {
  guard let row else { return .unavailable }

  if row.kind == .email,
    row.isSubstantivePrimary != false,
    row.bodyCompleteness != .teaser,
    let rawHTML = row.rawSourceText,
    !rawHTML.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  {
    return .html(rawHTML: rawHTML)
  }

  guard row.isSubstantivePrimary != false else { return .compactPreview }

  // A kept page reads as its article, so highlighting works on it as on mail.
  switch keptPage {
  case .preparing: return .preparing
  case let .article(html): return .html(rawHTML: html)
  case .none: break
  }

  guard let text = row.localNormalizedText,
    !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  else {
    return switch row.bodyCompleteness {
    case .full, .truncated: .unavailable
    case .teaser, .none: .preview
    }
  }

  return switch row.bodyCompleteness {
  case .full: .inline(text: text, isTruncated: false)
  case .truncated: .inline(text: text, isTruncated: true)
  case .teaser, .none: .preview
  }
}

extension ContentPieceReaderRequest.Row {
  /// What the Reader model turns into an article.
  public var keptPage: KeptPageSource? {
    capturedHTML.map {
      KeptPageSource(
        html: $0, address: canonicalURL.flatMap(URL.init(string:)), title: title, heldText: localNormalizedText)
    }
  }
  public var sender: String { SenderDisplayName.make(from: creator ?? publisher) }
  /// What Jon sees for the publisher. Mail stores the raw `From` header there, and it feeds identity.
  public var publisherName: String { SenderDisplayName.publisher(publisher) }
  public var senderHeader: String { creator ?? publisher }
  public var senderKey: String? { GmailHeaderParser.senderKey(from: senderHeader) }
}
