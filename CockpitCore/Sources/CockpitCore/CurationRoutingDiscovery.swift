import Foundation
import SQLiteData

private struct DiscoveredLocatorEvidence {
  var pieceIDs = Set<ContentPiece.ID>()
  var displayLabel: String
}

public enum RouteDecision: Equatable, Sendable {
  public enum Source: String, Equatable, Sendable {
    case followedStream
    case listID
    case sender
    case url
  }

  case transactional(bySenderCorrection: Bool)
  case rule(locator: String, source: Source, role: ContentRole, isJonsEdit: Bool)
  case promotionsDefault
  case noRule
  case muted(locator: String)

  var role: ContentRole? {
    switch self {
    case .transactional: .transactional
    case let .rule(_, _, role, _): role
    case .promotionsDefault: .offers
    case .noRule: .forYou
    case .muted: nil
    }
  }
}

func routeDecision(
  for contentPiece: ContentPiece?, candidates: [RouteCandidate],
  rules: [String: ContentRoleRoutingRule],
  editedRuleLocators: Set<String> = [],
  bySenderCorrection: Bool = false
) -> RouteDecision {
  if contentPiece?.emailTreatment == .transactional {
    return .transactional(bySenderCorrection: bySenderCorrection)
  }
  guard let matched = candidates
    .sorted(by: routeCandidatePrecedes)
    .compactMap({ candidate in
      matchingRule(for: candidate.locator, in: rules).map { (candidate, $0) }
    })
    .first
  else { return defaultsPromotionsToOffers(for: candidates) ? .promotionsDefault : .noRule }
  let (candidate, rule) = matched
  guard rule.isRouted else {
    return .muted(locator: CurationRouting.canonicalLocator(candidate.locator))
  }
  let source: RouteDecision.Source
  switch candidate.priority {
  case 0: source = .followedStream
  case 1: source = .listID
  case 2: source = .sender
  default: source = .url
  }
  let locator = CurationRouting.canonicalLocator(candidate.locator)
  return .rule(
    locator: locator, source: source, role: rule.role,
    isJonsEdit: editedRuleLocators.contains(locator))
}

public func messageInfoSentence(for decision: RouteDecision, section: ContentRole) -> String {
  switch decision {
  case let .transactional(bySenderCorrection):
    return bySenderCorrection
      ? "Transactional, because you corrected this sender."
      : "Transactional, because the message was classified as transactional."
  case let .rule(locator, source, _, isJonsEdit):
    let sourceName: String
    switch source {
    case .followedStream: sourceName = "followed Stream"
    case .listID: sourceName = "List-ID"
    case .sender: sourceName = "sender"
    case .url: sourceName = "URL"
    }
    let authorship = isJonsEdit ? "a rule you set" : "a seeded rule"
    return "\(section.displayName), because its \(sourceName) `\(locator)` has \(authorship)."
  case .promotionsDefault:
    return "Offers, because Gmail marked this message as Promotions."
  case .noRule:
    return "For you: no rule matches this sender or list."
  case let .muted(locator):
    return "Muted, because its locator `\(locator)` has a muted rule."
  }
}

extension CurationRouting {
  public static func role(for locator: String) -> ContentRole? {
    let rules = normalizedSeededRules()
    guard let rule = matchingRule(for: locator, in: rules) else { return .forYou }
    return rule.isRouted ? rule.role : nil
  }
}

private func discoveredDisplayLabel(
  for contentPiece: ContentPiece, artifact: ArtifactScreenRead, stream: Stream?
) -> String {
  let directLabels = [contentPiece.publisher, contentPiece.creator, stream?.publisher, stream?.name]
  if let label = directLabels.compactMap({ $0?.trimmedNonEmpty }).first {
    return label
  }
  if let provenanceText = artifact.providerProvenance,
    let provenance = try? JSONDecoder().decode(
      GmailArtifactProvenance.self, from: Data(provenanceText.utf8)),
    let sender = provenance.senderAddress?.trimmedNonEmpty
  {
    return sender
  }
  return "Unknown sender"
}

/// Returns one deterministic, configurable locator for each Gmail ContentPiece that has no
/// matching seeded or explicit rule. The query is observational: it does not create routing rows.
func discoveredGmailLocators(
  in db: Database,
  artifacts: [ArtifactScreenRead],
  rules: [String: ContentRoleRoutingRule],
  streamsByID: [Stream.ID: Stream]
) throws -> [DiscoveredLocator] {
  let contentPiecesByID = Dictionary(
    uniqueKeysWithValues: try ContentPiece.all.fetchAll(db).map { ($0.id, $0) })
  let artifactsByID = Dictionary(uniqueKeysWithValues: artifacts.map { ($0.id, $0) })
  var candidatesByContentPieceID: [ContentPiece.ID: [RouteCandidate]] = [:]
  for artifact in artifacts where artifact.transport == .gmail {
    guard let contentPieceID = artifact.contentPieceID else { continue }
    let stream = artifact.streamID.flatMap { streamsByID[$0] }
    candidatesByContentPieceID[contentPieceID, default: []].append(contentsOf: routeCandidates(
      for: artifact, stream: stream))
  }

  var discoveredByLocator: [String: DiscoveredLocatorEvidence] = [:]
  for contentPieceID in candidatesByContentPieceID.keys.sorted(by: {
    $0.uuidString < $1.uuidString
  }) {
    guard let candidates = candidatesByContentPieceID[contentPieceID], !candidates.isEmpty,
      let contentPiece = contentPiecesByID[contentPieceID],
      contentPiece.emailTreatment != .transactional,
      candidates.allSatisfy({ matchingRule(for: $0.locator, in: rules) == nil }),
      let candidate = candidates.sorted(by: routeCandidatePrecedes).first,
      !defaultsPromotionsToOffers(for: candidates),
      let artifact = artifactsByID[candidate.artifactID]
    else { continue }

    let locator = CurationRouting.canonicalLocator(candidate.locator)
    guard !locator.isEmpty else { continue }
    let stream = artifact.streamID.flatMap { streamsByID[$0] }
    let displayLabel = discoveredDisplayLabel(
      for: contentPiece, artifact: artifact, stream: stream)
    if var evidence = discoveredByLocator[locator] {
      evidence.pieceIDs.insert(contentPieceID)
      discoveredByLocator[locator] = evidence
    } else {
      discoveredByLocator[locator] = DiscoveredLocatorEvidence(
        pieceIDs: [contentPieceID], displayLabel: displayLabel)
    }
  }

  return discoveredByLocator.map { locator, evidence in
    DiscoveredLocator(
      locator: locator, displayLabel: evidence.displayLabel, pieceCount: evidence.pieceIDs.count)
  }.sorted { $0.locator < $1.locator }
}
