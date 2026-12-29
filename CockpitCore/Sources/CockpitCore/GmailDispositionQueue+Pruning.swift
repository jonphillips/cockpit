import Foundation

extension GmailDispositionQueue {
  func pruneSettledBatches() {
    pruneBatchReferences()
    let referencedIDs = Set(batchReferences.values.map(\.batchID))
    var newestSettledByOrigin: [Batch.Origin] = []
    let newestSettledIDs = Set(batches.reversed().compactMap { batch -> UUID? in
      guard batch.phase == .settled, batch.canUndo,
        !newestSettledByOrigin.contains(batch.origin) else { return nil }
      newestSettledByOrigin.append(batch.origin)
      return batch.id
    })
    batches.removeAll { batch in
      batch.phase == .settled
        && (!batch.canUndo || (!newestSettledIDs.contains(batch.id) && !referencedIDs.contains(batch.id)))
    }
  }

  func pruneBatchReferences() {
    batchReferences = batchReferences.filter { $0.value.owner != nil }
  }

}
