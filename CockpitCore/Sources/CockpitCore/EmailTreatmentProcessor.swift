import Foundation
import LLMClientKit
import SQLiteData
import Synchronization

/// Summarizes an offer and proposes one Find from its own body. Grab-bag issues remain whole and
/// readable without model processing.
public struct EmailTreatmentProcessor: Sendable {
  private let modelClient: any ModelClient
  private let processingCursor = EmailTreatmentProcessingCursor()
  private let now: @Sendable () -> Date

  public init(
    modelClient: any ModelClient = JudgmentModel.makeClient(),
    now: @escaping @Sendable () -> Date = Date.init
  ) {
    self.modelClient = modelClient
    self.now = now
  }

  /// Model failures leave the message visible with S7's plain treatment row. A treatment may add
  /// detail, never decide whether a curated item appears.
  @discardableResult
  public func process(
    emailContentPieceIDs: some Sequence<ContentPiece.ID>, in database: any DatabaseWriter
  ) async throws -> [EmailTreatmentDetails] {
    let ids = Array(Set(emailContentPieceIDs)).sorted { $0.uuidString < $1.uuidString }
    let candidates = try await database.read { db in
      try ids.compactMap { id in try candidate(for: id, in: db) }
    }
    var outputs: [EmailTreatmentDetails] = []
    for candidate in candidates {
      try Task.checkCancellation()
      if let output = try? await extract(candidate) {
        outputs.append(try await persist(output, in: database))
      }
    }
    return outputs
  }

  /// Retry-safe background work: use stored Today state, rotate the starting point, and attempt
  /// at most the requested number. Failed candidates remain eligible on later runs.
  @discardableResult
  public func processUnextractedPieces(
    limit: Int = 10, in database: any DatabaseWriter
  ) async throws -> (done: Int, waiting: Int) {
    let candidates = try await database.read { db in
      try TodayRequest().fetch(db).rows
        .filter { OfferPieces.isOffer(role: $0.role, treatment: $0.treatment) && $0.treatmentSummary == nil }
        .sorted { $0.arrivedAt > $1.arrivedAt }
        .compactMap { try candidate(for: $0.id, in: db) }
    }
    guard !candidates.isEmpty else { return (0, 0) }
    let selection = processingCursor.value.withLock { cursor -> [EmailTreatmentCandidate] in
      let timeSlot = Int(now().timeIntervalSince1970 / 60) % candidates.count
      let start = (cursor + timeSlot + candidates.count) % candidates.count
      let rotated = Array(candidates[start...]) + Array(candidates[..<start])
      let selected = Array(rotated.prefix(max(0, limit)))
      cursor = (start + max(1, selected.count)) % candidates.count
      return selected
    }
    let ids = selection.map(\.id)
    let output = try await process(emailContentPieceIDs: ids, in: database)
    return (output.count, max(0, candidates.count - output.count))
  }

  private func candidate(for id: ContentPiece.ID, in db: Database) throws -> EmailTreatmentCandidate? {
    guard let piece = try ContentPiece.find(id).fetchOne(db),
      piece.kind == .email,
      let treatment = extractionTreatment(
        role: try CurationRouting.resolution(for: id, in: db).role,
        treatment: piece.emailTreatment),
      try EmailTreatmentDetails.find(id).fetchOne(db)?.offerSummary == nil,
      let artifact = try (Artifact
        .where { $0.contentPieceID.eq(id) && $0.transport.eq(StreamTransport.gmail) }
        .order { $0.acquiredAt.desc() }
        .fetchOne(db))
    else { return nil }

    let text = try NormalizedTextOperations.text(for: id, in: db)
      ?? artifact.rawSourceText
      ?? piece.summary
    guard let text = text?.trimmedNonEmpty else { return nil }
    return EmailTreatmentCandidate(
      id: piece.id, treatment: treatment, title: piece.title, publisher: piece.publisher,
      text: String(text.prefix(12_000)))
  }

  private func extractionTreatment(
    role: ContentRole?, treatment: EmailTreatment?
  ) -> EmailTreatment? {
    OfferPieces.isOffer(role: role, treatment: treatment) ? .offer : nil
  }

  private func extract(_ candidate: EmailTreatmentCandidate) async throws -> EmailTreatmentOutput {
    let response = try await modelClient.completeStreaming(
      ModelRequest(
        tier: .onDevice, system: EmailTreatmentPrompt.system,
        prompt: try EmailTreatmentPrompt.make(candidate: candidate), maxTokens: 500,
        responseFormat: .jsonSchema(
          name: "cockpit_email_treatment", schema: EmailTreatmentPrompt.schema(for: candidate.treatment))))
    return try EmailTreatmentResponseDecoder.decode(
      response.text, candidate: candidate)
  }

  private func persist(_ output: EmailTreatmentOutput, in db: Database) throws -> EmailTreatmentDetails {
    let details = EmailTreatmentDetails(
      contentPieceID: output.contentPieceID, offerSummary: output.summary)
    try EmailTreatmentDetails.upsert { EmailTreatmentDetails.Draft(details) }.execute(db)
    return details
  }

  private func persist(
    _ output: EmailTreatmentOutput, in database: any DatabaseWriter
  ) async throws -> EmailTreatmentDetails {
    try await database.write { db in
      let details = try persist(output, in: db)
      if let find = output.find {
        try PendingFindOperations.persistOffer(find, for: output.contentPieceID, in: db)
      }
      return details
    }
  }
}

private struct EmailTreatmentCandidate: Codable, Sendable {
  let id: ContentPiece.ID
  let treatment: EmailTreatment
  let title: String
  let publisher: String
  let text: String
}

private enum EmailTreatmentOutput: Sendable {
  case offer(contentPieceID: ContentPiece.ID, summary: String, find: JudgmentFind?)

  var contentPieceID: ContentPiece.ID {
    switch self {
    case let .offer(contentPieceID, _, _): contentPieceID
    }
  }

  var summary: String {
    switch self {
    case let .offer(_, summary, _): summary
    }
  }

  var find: JudgmentFind? {
    switch self {
    case let .offer(_, _, find): find
    }
  }
}

private enum EmailTreatmentPrompt {
  static let offerPromptVersion = "m6-s-r13-offer-v2"

  static let system = """
  You organize one curated Gmail message at a time. Produce only the requested structured result.
  Do not rank it against any other message, decide whether it belongs in Today, infer personal
  knowledge, change provider state, or create a receiver-owned record.
  """

  static func make(candidate: EmailTreatmentCandidate) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let json = String(decoding: try encoder.encode(candidate), as: UTF8.self)
    switch candidate.treatment {
    case .offer:
      return """
      Prompt version: \(offerPromptVersion)

      Summarize this domain offer in one factual sentence, then extract exactly one useful Pending
      Find candidate. The Find is descriptive/provenance context for a future specialist app, not
      a purchase recommendation or canonical product record. Use only evidence in this message.
      Find definition: \(FindDefinition.promptText)
      Use a concise thing kind such as `wine`, `product`, `stay`, or `event`. This is only a routing
      hint; do not create a canonical product record.
      Return a JSON object with summary and find. Find has kind, name, descriptor, rationale, and
      optional sourceURL. Omit sourceURL when the message does not contain the exact URL.

      Message:
      \(json)
      """
    case .personal, .newsletter, .grabBag, .transactional:
      preconditionFailure("Only offers have model prompts.")
    }
  }

  static func schema(for treatment: EmailTreatment) -> JSONValue {
    let json: String
    switch treatment {
    case .offer:
      json = #"""
      {"type":"object","additionalProperties":false,"properties":{"summary":{"type":"string"},"find":{"type":"object","additionalProperties":false,"properties":{"kind":{"type":"string"},"name":{"type":"string"},"descriptor":{"type":"string"},"rationale":{"type":"string"},"sourceURL":{"type":"string"}},"required":["kind","name","descriptor","rationale"]}},"required":["summary","find"]}
      """#
    case .personal, .newsletter, .grabBag, .transactional:
      preconditionFailure("Only offers have schemas.")
    }
    return try! JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
  }
}

private enum EmailTreatmentResponseDecoder {
  private struct OfferResponse: Decodable {
    let summary: String
    let find: OfferFind
  }

  private struct OfferFind: Decodable {
    let kind: String
    let name: String
    let descriptor: String
    let rationale: String
    let sourceURL: String?
  }

  static func decode(
    _ text: String, candidate: EmailTreatmentCandidate
  ) throws -> EmailTreatmentOutput {
    let data = Data(text.utf8)
    switch candidate.treatment {
    case .offer:
      let response = try JSONDecoder().decode(OfferResponse.self, from: data)
      guard let summary = oneLine(response.summary) else { throw EmailTreatmentDecodingError.invalidOffer }
      guard !blank(response.find), !RecipeCandidateKind.matches(response.find.kind) else {
        return .offer(contentPieceID: candidate.id, summary: summary, find: nil)
      }
      guard valid(response.find) else { throw EmailTreatmentDecodingError.invalidOffer }
      let sourceURL = response.find.sourceURL?.trimmedNonEmpty.flatMap { url in
        candidate.text.contains(url) ? url : nil
      }
      let find = JudgmentFind(
        kind: response.find.kind, name: response.find.name,
        descriptor: response.find.descriptor, rationale: response.find.rationale,
        sourceURL: sourceURL, hints: [:])
      return .offer(contentPieceID: candidate.id, summary: summary, find: find)
    case .personal, .newsletter, .grabBag, .transactional:
      throw EmailTreatmentDecodingError.unsupportedTreatment
    }
  }

  private static func oneLine(_ value: String) -> String? {
    let normalized = value
      .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
      .joined(separator: " ")
      .trimmedNonEmpty
    guard let normalized, normalized.count <= 280 else { return nil }
    return normalized
  }

  private static func valid(_ find: OfferFind) -> Bool {
    find.kind.trimmedNonEmpty != nil
      && find.name.trimmedNonEmpty != nil
      && find.descriptor.trimmedNonEmpty != nil
      && find.rationale.trimmedNonEmpty != nil
  }

  private static func blank(_ find: OfferFind) -> Bool {
    find.kind.trimmedNonEmpty == nil
      && find.name.trimmedNonEmpty == nil
      && find.descriptor.trimmedNonEmpty == nil
      && find.rationale.trimmedNonEmpty == nil
      && find.sourceURL?.trimmedNonEmpty == nil
  }
}

private enum EmailTreatmentDecodingError: Error {
  case invalidOffer
  case unsupportedTreatment
}
