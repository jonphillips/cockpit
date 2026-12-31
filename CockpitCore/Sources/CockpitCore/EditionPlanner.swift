import Foundation
import SQLiteData

/// Everything the judgment pass and the entry writer need, gathered inside the composer's opening
/// transaction so the model call and the final write both work from one consistent snapshot.
struct EditionPlan: Sendable {
  var candidates: [JudgmentCandidate]
  var personalKnowledge: PersonalKnowledgeProjection
  /// Per-candidate facts judgment does not carry: whether an Essential Stream protects the piece,
  /// and (for carryovers) the predecessor entry to inherit from.
  var contexts: [ContentPiece.ID: EditionCandidateContext]
}

struct EditionCandidateContext: Sendable {
  /// Whether any Essential Stream carries this piece — a stream-level fact known before the piece
  /// is classified. Combined with substantive-primary at write time, it triggers the Essential
  /// guarantee (IMPLEMENTATION-CONTRACT §3).
  var isFromEssentialStream: Bool
  var carried: EditionCarriedPredecessor?
}

/// The prior-Edition entry a carried piece inherits from, so its successor preserves origin and
/// presentation when a re-judgment does not (IMPLEMENTATION-CONTRACT §3).
struct EditionCarriedPredecessor: Sendable {
  var firstAdmittedEditionID: Edition.ID
  var timesCarried: Int
  var section: JudgmentSection
  var rank: Int
  var rationale: String?
  var matchedPersonalKnowledgeClaimID: PersonalKnowledgeClaim.ID?
  var isFromEssentialStream: Bool
}

/// Gathers the uncurated tail's candidates — new arrivals plus carryovers — and the context each
/// needs. Gmail-backed material is curated input: Today organizes it by treatment and it never
/// reaches either Edition judgment pass. Pure reads; the composer runs this inside its Phase-1
/// transaction.
struct EditionPlanner: Sendable {
  func buildPlan(
    previousEditionID: Edition.ID?, since: Date?, ignoringEditionID: Edition.ID? = nil,
    on date: Date? = nil, in db: Database
  ) throws -> EditionPlan {
    let essentialStreamPieceIDs = try EditionOperations.essentialStreamPieceIDs(in: db)
    let excludedContentPieceIDs = try CurationRouting.snapshot(in: db)
      .editionExcludedContentPieceIDs.union(ListedFeeds.contentPieceIDs(in: db))
    let carriedByPiece = try carryovers(
      previousEditionID: previousEditionID, on: date, excluding: excludedContentPieceIDs, in: db)
    let newPieceIDs = try newPieceIDs(since: since, ignoringEditionID: ignoringEditionID, excluding: excludedContentPieceIDs, in: db)

    let candidatePieceIDs = Array(carriedByPiece.keys) + newPieceIDs
    let artifactIDs = try Artifact.acquiredContentPieceIDs(in: db)
    let judgedIDs = candidatePieceIDs.filter { artifactIDs.contains($0) }
    let builds = try candidateBuilds(for: judgedIDs, carriedByPiece: carriedByPiece, in: db)

    var candidates: [JudgmentCandidate] = []
    var contexts: [ContentPiece.ID: EditionCandidateContext] = [:]
    for candidate in builds {
      candidates.append(candidate)
      contexts[candidate.id] = EditionCandidateContext(
        isFromEssentialStream: artifactIDs.contains(candidate.id)
          ? essentialStreamPieceIDs.contains(candidate.id) : false,
        carried: carriedByPiece[candidate.id])
    }
    for (id, carried) in carriedByPiece where !artifactIDs.contains(id) {
      contexts[id] = EditionCandidateContext(
        isFromEssentialStream: carried.isFromEssentialStream, carried: carried)
    }

    let claims = try PersonalKnowledgeClaim.all.fetchAll(db)
    return EditionPlan(
      candidates: candidates,
      personalKnowledge: PersonalKnowledgeProjector.project(claims),
      contexts: contexts)
  }

}

extension EditionPlanner {
  /// Pieces whose latest entry before today is `carried`, whichever Edition that's in. A non-Essential
  /// one comes back only from an Edition of the last 7 days; an Essential one always does.
  func carryovers(
    previousEditionID: Edition.ID?, on date: Date?, excluding excludedContentPieceIDs: Set<ContentPiece.ID>, in db: Database
  ) throws -> [ContentPiece.ID: EditionCarriedPredecessor] {
    guard let previousEditionID, let previous = try Edition.find(previousEditionID).fetchOne(db) else { return [:] }
    let today = EditionDay.start(of: date ?? previous.date.addingTimeInterval(86_400))
    let editions = try Edition.where { $0.date.lt(today) }.order { $0.date.desc() }.fetchAll(db)
    let entries = try EditionEntry.fetchAll(db)
    let byEdition = Dictionary(grouping: entries, by: \.editionID)
    var latest: [ContentPiece.ID: (EditionEntry, Date)] = [:]
    for edition in editions {
      for entry in byEdition[edition.id] ?? [] where latest[entry.contentPieceID] == nil {
        latest[entry.contentPieceID] = (entry, edition.date)
      }
    }
    let emails = Set(try ContentPiece.where { $0.kind.eq(ContentKind.email) }.select(\.id).fetchAll(db))
    let artifacts = try Artifact.acquiredContentPieceIDs(in: db)
    let essential = try EditionOperations.essentialStreamPieceIDs(in: db)
    let substantive = Set(try ContentPiece.where { $0.isSubstantivePrimary.eq(true) }.select(\.id).fetchAll(db))
    var result: [ContentPiece.ID: EditionCarriedPredecessor] = [:]
    for (entry, editionDate) in latest.values where entry.entryState == .carried
      && !excludedContentPieceIDs.contains(entry.contentPieceID) && !emails.contains(entry.contentPieceID)
    {
      let fromEssential = artifacts.contains(entry.contentPieceID)
        ? essential.contains(entry.contentPieceID) : entry.isFromEssentialStream
      if !(fromEssential && substantive.contains(entry.contentPieceID))
        && today.timeIntervalSince(editionDate) > 7 * 86_400 { continue }
      result[entry.contentPieceID] = EditionCarriedPredecessor(
        firstAdmittedEditionID: entry.firstAdmittedEditionID, timesCarried: entry.timesCarried,
        section: entry.section, rank: entry.rank, rationale: entry.rationale,
        matchedPersonalKnowledgeClaimID: entry.matchedPersonalKnowledgeClaimID,
        isFromEssentialStream: fromEssential)
    }
    return result
  }

  /// Pieces ingested since the previous Edition and never yet surfaced. A piece with any existing
  /// entry (carried, or terminal) is excluded — carryovers arrive via `carryovers`, and a
  /// resolved/dismissed/aged piece is not reconsidered without an explicit request.
  func newPieceIDs(
    since: Date?, ignoringEditionID: Edition.ID?, excluding excludedContentPieceIDs: Set<ContentPiece.ID>, in db: Database
  ) throws -> [ContentPiece.ID] {
    let existingEntryPieceIDs: Set<ContentPiece.ID>
    if let ignoringEditionID {
      existingEntryPieceIDs = Set(try EditionEntry.where { $0.editionID.neq(ignoringEditionID) }
        .select(\.contentPieceID).fetchAll(db))
    } else {
      existingEntryPieceIDs = Set(try EditionEntry.select(\.contentPieceID).fetchAll(db))
    }
    let candidatePieces: [ContentPiece.ID]
    if let since {
      candidatePieces = try ContentPiece.where { $0.createdAt > since }.select(\.id).fetchAll(db)
    } else {
      candidatePieces = try ContentPiece.select(\.id).fetchAll(db)
    }
    let screenedStreams = try Stream.where { $0.handling.eq(StreamHandling.following) }.select(\.id).fetchAll(db)
    let screened = Set(try Artifact.where {
      $0.transport.neq(StreamTransport.gmail) && $0.streamID.in(screenedStreams.map { $0 as Stream.ID? })
    }.select(\.contentPieceID).fetchAll(db).compactMap { $0 })
    let kept = try Artifact.keptFirstContentPieceIDs(in: db)
    return candidatePieces.filter {
      screened.contains($0) && !existingEntryPieceIDs.contains($0) && !excludedContentPieceIDs.contains($0)
        && !kept.contains($0)
    }
  }

}

extension EditionPlanner {
  /// Assemble a `JudgmentCandidate` per piece. One piece can have several (Artifact, Stream) rows;
  /// the representative Stream is an Essential one if any, so its posture is what judgment sees.
  /// Carryovers carry their `carriedEntry` context so the judge re-judges them sighted — it can tell
  /// a carryover from a fresh arrival and see how often it has already been shown (S2 CarriedEntryContext).
  private func candidateBuilds(
    for pieceIDs: [ContentPiece.ID],
    carriedByPiece: [ContentPiece.ID: EditionCarriedPredecessor],
    in db: Database
  ) throws -> [JudgmentCandidate] {
    guard !pieceIDs.isEmpty else { return [] }
    let rows = try ContentPiece
      .where { $0.id.in(pieceIDs) }
      .leftJoin(Artifact.all) { $1.contentPieceID.eq($0.id) && $1.transport.neq(StreamTransport.web) }
      .leftJoin(Stream.all) { $1.streamID.eq($2.id) }
      .leftJoin(InterestArea.all) { $2.interestAreaID.eq($3.id) }
      .leftJoin(LocalNormalizedText.all) { $0.id.eq($4.contentPieceID) }
      .select {
        CandidateBuildRow.Columns(
          pieceID: $0.id, kind: $0.kind, title: $0.title, creator: $0.creator,
          publisher: $0.publisher, publishedAt: $0.publishedAt, canonicalURL: $0.canonicalURL,
          bodyCompleteness: $0.bodyCompleteness,
          normalizedText: $4.normalizedText, streamName: $2.name, handling: $2.handling,
          handlingGuidance: $2.handlingGuidance, streamIsEssential: $2.isEssential,
          interestAreaName: $3.name, interestAreaGuidance: $3.guidance)
      }
      .fetchAll(db)

    var rowsByPiece: [ContentPiece.ID: [CandidateBuildRow]] = [:]
    for row in rows { rowsByPiece[row.pieceID, default: []].append(row) }

    return pieceIDs.compactMap { pieceID in
      guard let pieceRows = rowsByPiece[pieceID], let first = pieceRows.first else { return nil }
      let representative = pieceRows.first(where: { $0.streamIsEssential == true }) ?? first
      let carriedEntry = carriedByPiece[pieceID].map {
        // `timesCarried` is the count this candidate will carry if re-admitted (predecessor + this
        // boundary) — the fatigue signal the judge should weigh. Its prior entry is `carried` by
        // definition; the pre-carry seen/admitted state is not preserved through the boundary.
        CarriedEntryContext(
          timesCarried: $0.timesCarried + 1, entryState: EditionEntryState.carried.rawValue)
      }
      return JudgmentCandidate(
        id: pieceID, kind: first.kind.rawValue, title: first.title, creator: first.creator,
        publisher: first.publisher, publishedAt: first.publishedAt, canonicalURL: first.canonicalURL,
        normalizedText: first.normalizedText ?? "", bodyCompleteness: first.bodyCompleteness,
        stream: StreamContext(
          name: representative.streamName ?? first.publisher,
          handling: representative.handling?.rawValue ?? StreamHandling.following.rawValue,
          handlingGuidance: representative.handlingGuidance ?? "",
          isEssential: representative.streamIsEssential ?? false),
        interestArea: InterestAreaContext(
          name: representative.interestAreaName ?? "General",
          guidance: representative.interestAreaGuidance ?? ""),
        carriedEntry: carriedEntry)
    }
  }
}

/// One (ContentPiece, Stream) row used to assemble a `JudgmentCandidate`. A piece with several
/// Artifacts yields several rows, grouped and reduced to one representative Stream in the planner.
@Selection
struct CandidateBuildRow: Sendable {
  let pieceID: ContentPiece.ID
  let kind: ContentKind
  let title: String
  let creator: String?
  let publisher: String
  let publishedAt: Date?
  let canonicalURL: String?
  let bodyCompleteness: BodyCompleteness?
  let normalizedText: String?
  let streamName: String?
  let handling: StreamHandling?
  let handlingGuidance: String?
  let streamIsEssential: Bool?
  let interestAreaName: String?
  let interestAreaGuidance: String?
}
