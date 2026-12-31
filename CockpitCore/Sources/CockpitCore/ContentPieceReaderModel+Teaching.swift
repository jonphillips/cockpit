import Foundation
import LLMClientKit
import SQLiteData

extension ContentPieceReaderModel {
  /// The Reader collects teaching inline. Submitting asks the model for a narrow proposal, but the
  /// proposal remains non-canonical until `saveTeachingButtonTapped` receives explicit confirmation.
  public func submitTeachingReason() async {
    guard let row else { return }
    let reason = teachingReason.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !reason.isEmpty else { return }

    teachingReason = reason
    teachingStage = nil
    errorMessage = nil
    isReviewingTeaching = true
    defer { isReviewingTeaching = false }
    do {
      let provider = PersonalKnowledgeModel.resolveImportProvider(
        preferred: preferenceStore.preferred(),
        isConfigured: { apiKeyStore.key($0) != nil }
      )
      teachingProviderDescription = provider?.displayName ?? "the on-device model"
      let claims = try await database.read { db in try PersonalKnowledgeClaim.all.fetchAll(db) }
      let proposal = try await PersonalKnowledgeReconciler(modelClient: modelClient).teachFromReader(
        reason: reason, contentTitle: row.title, publisher: row.publisher, summary: row.summary,
        existingClaims: claims, provider: provider
      )
      guard let proposal else {
        errorMessage = "Cockpit couldn't identify a new durable understanding from that teaching."
        return
      }
      teachingStage = .proposal(proposal)
      errorMessage = nil
    } catch is CancellationError {
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  public func cancelTeaching() {
    teachingStage = nil
    teachingReason = ""
  }

  public func saveTeachingButtonTapped() async {
    guard case let .proposal(proposal) = teachingStage, let row else { return }
    let reason = teachingReason
    let teachingID = uuid()
    let claimID = uuid()
    let date = now
    do {
      try await database.write { db in
        try PersonalKnowledgeOperations.applyReaderTeaching(
          proposal, reason: reason, contentPieceID: row.id, teachingID: teachingID, claimID: claimID,
          at: date, in: db
        )
      }
      try await $readerTeaching.load()
      cancelTeaching()
      errorMessage = nil
    } catch is CancellationError {
    } catch {
      errorMessage = error.localizedDescription
    }
  }
}
