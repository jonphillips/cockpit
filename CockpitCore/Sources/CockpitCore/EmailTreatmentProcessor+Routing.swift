import SQLiteData

extension EmailTreatmentProcessor {
  /// Processes pending Gmail details at the moved locator through canonical CurationRouting.
  @discardableResult
  public func processUnextractedPieces(
    for locator: String, in database: any DatabaseWriter
  ) async throws -> [EmailTreatmentDetails] {
    let canonicalLocator = CurationRouting.canonicalLocator(locator)
    let ids = try await database.read { db in
      let extractedIDs = Set(try EmailTreatmentDetails.all.fetchAll(db)
        .filter { $0.offerSummary != nil }.map(\.contentPieceID))
      // A piece is a candidate when it has a Gmail artifact, but its resolution sees every artifact
      // of the piece, whatever the transport, exactly as `resolution(for:in:)` does.
      var artifactsByPieceID: [ContentPiece.ID: [ArtifactScreenRead]] = [:]
      for artifact in try ArtifactScreenRead.fetchAll(db) {
        guard let contentPieceID = artifact.contentPieceID else { continue }
        artifactsByPieceID[contentPieceID, default: []].append(artifact)
      }
      var pendingIDs: [ContentPiece.ID] = []
      for (id, artifacts) in artifactsByPieceID
      where !extractedIDs.contains(id) && artifacts.contains(where: { $0.transport == .gmail }) {
        if try CurationRouting.resolution(for: id, artifacts: artifacts, in: db).locator == canonicalLocator {
          pendingIDs.append(id)
        }
      }
      return pendingIDs
    }
    return try await process(emailContentPieceIDs: ids, in: database)
  }
}
