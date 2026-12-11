import Foundation

struct GmailDeltaReadResult: Sendable {
  let message: GmailInboxMessage?
  let labels: GmailInboxLabels?
  let artifactID: UUID?
  let change: GmailInboxChange
  let departed: Bool
  let failure: GmailInboxMessageFailure?
  let isFullRead: Bool
  /// A read the run's cancellation stopped. It isn't a read, a write, or a failure in the breakdown.
  var wasCancelled = false
  let readingSeconds: Double
}

struct GmailDeltaReadRequest: Sendable {
  let change: GmailInboxChange
  let artifactID: UUID?
  let newArtifactID: UUID?
}

actor GmailDeltaReadBuffer {
  private var values: [GmailDeltaReadResult] = []
  private var finished = false
  private var waiter: CheckedContinuation<Void, Never>?

  func append(_ value: GmailDeltaReadResult) {
    values.append(value)
    waiter?.resume()
    waiter = nil
  }

  func finish() {
    finished = true
    waiter?.resume()
    waiter = nil
  }

  func nextBatch() async -> [GmailDeltaReadResult]? {
    while values.isEmpty && !finished {
      await withCheckedContinuation { waiter = $0 }
    }
    guard !values.isEmpty else { return nil }
    defer { values.removeAll(keepingCapacity: true) }
    return values
  }
}

extension GmailInboxIngestor {
  static func readDeltaContinuously(
    requests: [GmailDeltaReadRequest], limit: Int, accountID: String, acquiredAt: Date,
    namespace: UUID, client: GmailInboxClient, buffer: GmailDeltaReadBuffer
  ) async {
    var iterator = requests.makeIterator()
    await withTaskGroup(of: GmailDeltaReadResult.self) { group in
      for _ in 0..<limit {
        guard let request = iterator.next() else { break }
        addRead(request, accountID: accountID, acquiredAt: acquiredAt,
          namespace: namespace, client: client, to: &group)
      }
      while let result = await group.next() {
        await buffer.append(result)
        guard !Task.isCancelled, let request = iterator.next() else { continue }
        addRead(request, accountID: accountID, acquiredAt: acquiredAt,
          namespace: namespace, client: client, to: &group)
      }
    }
    await buffer.finish()
  }

  private static func addRead(
    _ request: GmailDeltaReadRequest, accountID: String, acquiredAt: Date,
    namespace: UUID, client: GmailInboxClient,
    to group: inout TaskGroup<GmailDeltaReadResult>
  ) {
    group.addTask {
      let providerID = stableProviderID(accountID: accountID, messageID: request.change.id)
      return await readDelta(request.change, artifactID: request.artifactID, newArtifactID: request.newArtifactID,
        providerID: providerID, accountID: accountID, acquiredAt: acquiredAt,
        namespace: namespace, client: client)
    }
  }

  static func newestFirst(_ changes: [GmailInboxChange]) -> [GmailInboxChange] {
    Array(changes.reversed())
  }

  static func readDelta(
    _ change: GmailInboxChange, artifactID: UUID?, newArtifactID: UUID?,
    providerID: String, accountID: String, acquiredAt: Date, namespace: UUID,
    client: GmailInboxClient
  ) async -> GmailDeltaReadResult {
    let isFullRead = artifactID == nil
    let readStarted = ProcessInfo.processInfo.systemUptime
    do {
      if let artifactID {
        let labels = try await client.readLabels(change.id)
        let reading = ProcessInfo.processInfo.systemUptime - readStarted
        try Task.checkCancellation()
        return GmailDeltaReadResult(
          message: nil, labels: labels, artifactID: artifactID, change: change, departed: false,
          failure: nil, isFullRead: false, readingSeconds: reading)
      }
      let message = try await client.readMessage(change.id, change.category)
      let reading = ProcessInfo.processInfo.systemUptime - readStarted
      try Task.checkCancellation()
      guard let newArtifactID else { throw GmailInboxClientError.unsupportedIncrementalRead }
      return GmailDeltaReadResult(
        message: message, labels: nil, artifactID: newArtifactID, change: change, departed: false,
        failure: nil, isFullRead: true, readingSeconds: reading)
    } catch let error where error is CancellationError || Task.isCancelled {
      // URLSession reports a cancelled request as `URLError.cancelled`, not `CancellationError`.
      return GmailDeltaReadResult(
        message: nil, labels: nil, artifactID: artifactID, change: change, departed: false,
        failure: nil, isFullRead: isFullRead, wasCancelled: true,
        readingSeconds: ProcessInfo.processInfo.systemUptime - readStarted)
    } catch let error as GmailInboxError where error.status == 404 {
      return GmailDeltaReadResult(
        message: nil, labels: nil, artifactID: artifactID, change: change, departed: artifactID != nil,
        failure: nil, isFullRead: isFullRead,
        readingSeconds: ProcessInfo.processInfo.systemUptime - readStarted)
    } catch {
      return GmailDeltaReadResult(
        message: nil, labels: nil, artifactID: artifactID, change: change, departed: false,
        failure: GmailInboxMessageFailure(messageID: change.id, description: error.localizedDescription),
        isFullRead: isFullRead,
        readingSeconds: ProcessInfo.processInfo.systemUptime - readStarted)
    }
  }
}
