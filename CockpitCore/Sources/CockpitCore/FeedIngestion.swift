import Dependencies
import Foundation
import SQLiteData

public enum FeedDiscovery {
  public static func discover(
    from url: URL,
    using client: FeedClient
  ) async throws -> (url: URL, feed: ParsedFeed) {
    let initialDocument = try await client.load(url)
    if let feed = try? FeedParser.parse(initialDocument) {
      return (url, feed)
    }
    guard let alternateURL = alternateFeedURL(in: initialDocument, relativeTo: url) else {
      throw FeedDiscoveryError.noAlternateFeed(url)
    }
    let alternateDocument = try await client.load(alternateURL)
    return (alternateURL, try FeedParser.parse(alternateDocument))
  }

  static func alternateFeedURL(in html: Data, relativeTo sourceURL: URL) -> URL? {
    guard let source = String(data: html, encoding: .utf8) else { return nil }
    let links = source.matches(for: "(?is)<link\\b[^>]*>")
    for link in links {
      let attributes = Dictionary(uniqueKeysWithValues: link.attributePairs)
      guard attributes["rel"]?.lowercased().split(separator: " ").contains("alternate") == true,
        let type = attributes["type"]?.lowercased(),
        ["application/rss+xml", "application/atom+xml"].contains(type),
        let href = attributes["href"],
        let url = URL(string: href, relativeTo: sourceURL)?.absoluteURL
      else { continue }
      return url
    }
    return nil
  }
}
public struct FeedIngestor {
  @Dependency(\.uuid) private var uuid

  public let client: FeedClient
  public let identityNamespace: UUID
  public let now: @Sendable () -> Date
  let writeClock: @Sendable () -> Double
  let recordWrite: @Sendable (MorningPrepWriteMeasurement) -> Void

  public init(
    client: FeedClient = .live,
    identityNamespace: UUID = ContentIdentity.cockpitNamespace,
    now: @escaping @Sendable () -> Date = Date.init,
    writeClock: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime },
    recordWrite: @escaping @Sendable (MorningPrepWriteMeasurement) -> Void = { _ in }
  ) {
    self.client = client
    self.identityNamespace = identityNamespace
    self.now = now
    self.writeClock = writeClock
    self.recordWrite = recordWrite
  }

  @discardableResult
  public func ingest(
    stream: Stream,
    into database: any DatabaseWriter
  ) async throws -> [ContentPiece] {
    guard let streamURL = URL(string: stream.locator) else {
      throw FeedDiscoveryError.invalidURL(stream.locator)
    }
    let discovery: (url: URL, feed: ParsedFeed)
    do {
      discovery = try await FeedDiscovery.discover(from: streamURL, using: client)
    } catch {
      if Self.isCancellation(error) { throw error }
      await markFailed(stream: stream, error: error, in: database)
      throw error
    }
    let acquiredAt = now()
    let artifactIDs = discovery.feed.entries.map { _ in uuid() }
    let namespace = identityNamespace
    let transport = discovery.feed.transport
    let entries = discovery.feed.entries
    do {
      return try await measuredDatabaseWrite(to: database, clock: writeClock, record: recordWrite) { db in
        let pieces = try zip(entries, artifactIDs).map { entry, artifactID in
          try Self.record(
            entry: entry,
            artifactID: artifactID,
            stream: stream,
            transport: transport,
            acquiredAt: acquiredAt,
            namespace: namespace,
            in: db
          )
        }
        try StreamPollState.upsert {
          StreamPollState.Draft(
            streamID: stream.id,
            health: .healthy,
            lastReceivedAt: acquiredAt,
            consecutiveFailureCount: 0,
            lastFailureDescription: nil
          )
        }.execute(db)
        return pieces
      }
    } catch {
      if Self.isCancellation(error) { throw error }
      await markFailed(stream: stream, error: error, in: database)
      throw error
    }
  }

  private func markFailed(stream: Stream, error: any Error, in database: any DatabaseWriter) async {
    let description = error.localizedDescription
    try? await measuredDatabaseWrite(to: database, clock: writeClock, record: recordWrite) { db in
      let previous = try StreamPollState.find(stream.id).fetchOne(db)
      try StreamPollState.upsert {
        StreamPollState.Draft(
          streamID: stream.id,
          health: .failed,
          lastReceivedAt: previous?.lastReceivedAt,
          consecutiveFailureCount: (previous?.consecutiveFailureCount ?? 0) + 1,
          lastFailureDescription: description
        )
      }.execute(db)
    }
  }

  private static func isCancellation(_ error: any Error) -> Bool {
    if error is CancellationError { return true }
    return (error as? URLError)?.code == .cancelled
  }
}

/// The ingest core: pure static steps over one feed entry, kept out of the ingestor's own
/// body so the type stays a thin orchestrator (swift-style §2).
extension FeedIngestor {
  /// Upserts the ContentPiece for one feed entry and records its Artifact, preserving
  /// everything the feed does not own: judgment output, readable text, and first-seen time.
  private static func record(
    entry: FeedEntry,
    artifactID: UUID,
    stream: Stream,
    transport: StreamTransport,
    acquiredAt: Date,
    namespace: UUID,
    in db: Database
  ) throws -> ContentPiece {
    let input = ContentIdentityInput(
      canonicalURL: entry.canonicalURL,
      providerStableID: entry.providerID,
      feedGUID: entry.guid,
      feedGUIDIsPermanent: entry.guidIsPermanent,
      title: entry.title,
      publisher: stream.publisher,
      publishedAt: entry.publishedAt
    )
    let id = ContentIdentity.derive(for: input, namespace: namespace)
    let canonicalURL = entry.canonicalURL.flatMap(ContentIdentity.normalizedURLString)
    let existing = try ContentPiece.find(id).fetchOne(db)
    let kind = FeedContentKind.infer(from: entry.canonicalURL)
    let creator = entry.creator ?? existing?.creator
    let publishedAt = entry.publishedAt ?? existing?.publishedAt
    var text = entry.normalizedText
    var completeness = BodyCompletenessDetector.detect(entry: entry) ?? existing?.bodyCompleteness
    if try KeptPageOperations.protectsHeldText(
      for: id, against: text, completeness: completeness, held: existing?.bodyCompleteness, in: db)
    {
      text = nil
      completeness = existing?.bodyCompleteness
    }
    let piece: ContentPiece
    if let existing {
      try updateSourceFields(
        of: existing, kind: kind, title: entry.title, creator: creator, publisher: stream.publisher,
        publishedAt: publishedAt, canonicalURL: canonicalURL, completeness: completeness, in: db)
      piece = try ContentPiece.find(id).fetchOne(db) ?? existing
    } else {
      piece = ContentPiece(
        id: id, kind: kind, title: entry.title, creator: creator, publisher: stream.publisher,
        publishedAt: publishedAt, canonicalURL: canonicalURL, bodyCompleteness: completeness,
        createdAt: acquiredAt)
      try ContentPiece.insert { ContentPiece.Draft(piece) }.execute(db)
    }
    if let text, try NormalizedTextOperations.text(for: id, in: db) != text {
      try NormalizedTextOperations.store(text, for: id, in: db)
    }
    try NormalizedTextOperations.supplyLibraryTextIfMissing(for: id, in: db)
    try insertArtifactIfNew(
      entry: entry,
      artifactID: artifactID,
      stream: stream,
      transport: transport,
      canonicalURL: canonicalURL,
      contentPieceID: id,
      acquiredAt: acquiredAt,
      in: db
    )
    return piece
  }

  /// An Artifact is one acquisition event. Re-polling a Stream that still lists an entry is
  /// not a new acquisition, so an existing row for this (Stream, entry) is left untouched.
  private static func insertArtifactIfNew(
    entry: FeedEntry,
    artifactID: UUID,
    stream: Stream,
    transport: StreamTransport,
    canonicalURL: String?,
    contentPieceID: ContentPiece.ID,
    acquiredAt: Date,
    in db: Database
  ) throws {
    let providerID = (entry.providerID ?? entry.guid)?.feedNilIfEmpty
    let existing: Artifact?
    if let providerID {
      existing = try Artifact.where {
        $0.streamID.eq(stream.id) && $0.providerID.eq(providerID)
      }.fetchOne(db)
    } else if let canonicalURL {
      existing = try Artifact.where {
        $0.streamID.eq(stream.id) && $0.providerID.is(nil) && $0.canonicalURL.eq(canonicalURL)
      }.fetchOne(db)
    } else {
      // A feed entry without a GUID/provider ID or canonical URL still has its derived
      // ContentPiece identity. It is the stable per-Stream fallback that keeps each re-poll
      // from recording another indistinguishable Artifact.
      existing = try Artifact.where {
        $0.streamID.eq(stream.id) && $0.contentPieceID.eq(contentPieceID)
      }.fetchOne(db)
    }
    guard existing == nil else { return }
    let artifact = Artifact(
      id: artifactID,
      streamID: stream.id,
      transport: transport,
      providerID: providerID,
      canonicalURL: canonicalURL,
      acquiredAt: acquiredAt,
      rawSourceText: entry.bodyHTML ?? entry.descriptionHTML,
      contentPieceID: contentPieceID
    )
    try Artifact.insert { Artifact.Draft(artifact) }.execute(db)
  }
}
