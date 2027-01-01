@preconcurrency import Combine
import ConcurrencyExtras
import Dependencies
import Foundation
import GRDB
import SQLiteData
import Sharing

public protocol CockpitFetchKeyRequest<Value>: FetchKeyRequest {
  static var observedTables: [String] { get }
}

/// Cockpit uses constant table regions so GRDB can refresh observations on a reader after writes.
/// SQLiteData 1.13.0's `@Fetch` uses dynamic tracking, which fetches on the writer at commit return.
/// Remove this key when SQLiteData offers a constant-region option (morning-prep-readers brief).
@propertyWrapper
@dynamicMemberLookup
public struct CockpitFetch<Value: Sendable>: Sendable {
  private let sharedReader: SharedReader<Value>

  public var wrappedValue: Value { sharedReader.wrappedValue }
  public var projectedValue: Self { self }

  public init(wrappedValue: Value) {
    sharedReader = SharedReader(value: wrappedValue)
  }

  public init(wrappedValue: Value, _ request: some CockpitFetchKeyRequest<Value>, database: (any DatabaseReader)? = nil) {
    sharedReader = SharedReader(
      wrappedValue: wrappedValue, CockpitFetchKey(request: request, database: database))
  }

  public subscript<Member>(dynamicMember keyPath: KeyPath<Value, Member>) -> SharedReader<Member> {
    sharedReader[dynamicMember: keyPath]
  }

  public func load() async throws {
    try await sharedReader.load()
  }

  public func load(_ request: some CockpitFetchKeyRequest<Value>, database: (any DatabaseReader)? = nil) async throws {
    try await sharedReader.load(CockpitFetchKey(request: request, database: database))
  }
}

private struct CockpitFetchKey<Value: Sendable>: SharedReaderKey {
  let database: any DatabaseReader
  let request: any CockpitFetchKeyRequest<Value>
  #if DEBUG
    let isDefaultDatabase: Bool
  #endif
  @Dependency(\.self) var dependencies
  private let scheduler = CockpitImmediateScheduler()

  var id: AnyHashable { AnyHashable(CockpitFetchKeyID(database: ObjectIdentifier(database), request: AnyHashable(request))) }

  init(request: some CockpitFetchKeyRequest<Value>, database: (any DatabaseReader)? = nil) {
    @Dependency(\.defaultDatabase) var defaultDatabase
    self.database = database ?? defaultDatabase
    self.request = request
    #if DEBUG
      // SQLiteData's package-scoped test label is intentionally not public.
      self.isDefaultDatabase = self.database.configuration.label == "co.pointfree.SQLiteData.testValue"
    #endif
  }

  func load(context: LoadContext<Value>, continuation: LoadContinuation<Value>) {
    #if DEBUG
      guard !isDefaultDatabase else {
        continuation.resumeReturningInitialValue()
        return
      }
    #endif
    guard case .userInitiated = context else {
      continuation.resumeReturningInitialValue()
      return
    }
    withEscapedDependencies { dependencies in
      database.asyncRead { result in
        let value = result.flatMap { db in
          Result { try dependencies.yield { try request.fetch(db) } }
        }
        scheduler.schedule {
          switch value {
          case let .success(value): continuation.resume(returning: value)
          case let .failure(error): continuation.resume(throwing: error)
          }
        }
      }
    }
  }

  func subscribe(context: LoadContext<Value>, subscriber: SharedSubscriber<Value>) -> SharedSubscription {
    #if DEBUG
      guard !isDefaultDatabase else { return SharedSubscription {} }
    #endif
    let observation = withEscapedDependencies { dependencies in
      ValueObservation.tracking(
        regions: type(of: request).observedTables.map { Table($0) },
        fetch: { db in Result { try dependencies.yield { try request.fetch(db) } } })
    }
    let dropFirst: Bool
    switch context {
    case .initialValue: dropFirst = false
    case .userInitiated: dropFirst = true
    }
    let cancellable = observation.publisher(in: database, scheduling: scheduler)
      .dropFirst(dropFirst ? 1 : 0)
      .sink { completion in
        if case let .failure(error) = completion { subscriber.yield(throwing: error) }
      } receiveValue: { result in
        switch result {
        case let .success(value): subscriber.yield(value)
        case let .failure(error): subscriber.yield(throwing: error)
        }
      }
    return SharedSubscription { cancellable.cancel() }
  }
}

private struct CockpitImmediateScheduler: ValueObservationScheduler {
  func immediateInitialValue() -> Bool { true }
  func schedule(_ action: @escaping @Sendable () -> Void) { action() }
}

private struct CockpitFetchKeyID: Hashable {
  let database: ObjectIdentifier
  let request: AnyHashable
}

extension ContentPieceListRequest {
  public static var observedTables: [String] { ["contentPieces", "artifacts", "streams", "laterMemberships", "libraryMemberships"] }
}
extension ContentPieceReaderRequest {
  public static var observedTables: [String] { ["contentPieces", "artifacts", "laterMemberships", "libraryMemberships", "localNormalizedTexts", "localAvailabilities", "notes"] }
}
extension CurrentEditionRequest {
  public static var observedTables: [String] { ["editions", "editionEntries", "contentPieces"] }
}
extension FollowingRequest {
  public static var observedTables: [String] { ["streams", "interestAreas", "streamPollStates"] }
}
extension MatchedPersonalKnowledgeClaimRequest {
  public static var observedTables: [String] { ["personalKnowledgeClaims"] }
}
extension OfferReviewRequest {
  public static var observedTables: [String] { TodayRequest.observedTables + ["pendingFinds"] }
}
extension PendingFindForContentPieceRequest {
  public static var observedTables: [String] { ["pendingFinds"] }
}
extension PendingFindListRequest {
  public static var observedTables: [String] { TodayRequest.observedTables + ["pendingFinds", "contentPieces", "streams", "artifacts", "notes"] }
}
extension PersonalKnowledgeHypothesisRequest {
  public static var observedTables: [String] { ["contentPieces", "pendingFinds", "personalKnowledgeClaims"] }
}
extension PersonalKnowledgeRequest {
  public static var observedTables: [String] { ["personalKnowledgeClaims"] }
}
extension ReaderTeachingClaimRequest {
  public static var observedTables: [String] { ["personalKnowledgeTeachings", "personalKnowledgeClaims"] }
}
extension RecentTrashRequest {
  public static var observedTables: [String] { ["gmailDispositionLogEntries", "artifacts", "contentPieces"] }
}
extension StreamHandlingRequest {
  public static var observedTables: [String] { ["streams", "contentPieces", "artifacts"] }
}
extension TodayReadingQueueRequest {
  public static var observedTables: [String] { ["artifacts", "streams", "contentPieces", "contentRoleRoutingRules", "gmailSeriesDispositions", "todayAttentions", "gmailDispositionLogEntries", "editions", "editionEntries"] }
}
extension TodayRequest {
  public static var observedTables: [String] { ["artifacts", "streams", "contentPieces", "contentRoleRoutingRules", "gmailSeriesDispositions", "todayAttentions", "gmailDispositionLogEntries", "emailTreatmentDetails", "emailSenderTreatmentOverrides"] }
}
extension TransactionalCorrectionRequest {
  public static var observedTables: [String] { ["emailSenderTreatmentOverrides"] }
}
extension DailyLinkRequest {
  public static var observedTables: [String] { ["dailyLinks"] }
}
extension GmailDispositionPolicyRequest {
  public static var observedTables: [String] { ["gmailDispositionPolicies"] }
}
extension ListedFeedsRequest {
  public static var observedTables: [String] { ["streams", "artifacts", "contentPieces", "listedPieceMarks"] }
}
