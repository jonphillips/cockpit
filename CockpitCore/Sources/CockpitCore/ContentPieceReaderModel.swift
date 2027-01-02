import Dependencies
import Foundation
import LLMClientKit
import Observation
import SQLiteData

/// Owns the Reader's ContentPiece-intrinsic state and idempotent membership writes. Edition-only
/// state remains in `EditionModel` so a Library/Later read can never manufacture an Edition action.
@MainActor
@Observable
public final class ContentPieceReaderModel {
  @ObservationIgnored @Dependency(\.defaultDatabase) var database
  @ObservationIgnored @Dependency(\.date.now) var now
  @ObservationIgnored @Dependency(\.modelClient) var modelClient
  @ObservationIgnored @Dependency(\.apiKeyStore) var apiKeyStore
  @ObservationIgnored @Dependency(\.markUpModelClient) var markUpModelClient
  @ObservationIgnored @Dependency(\.frontierPreferenceStore) var preferenceStore
  @ObservationIgnored @Dependency(\.emailZoomPreferenceStore) var emailZoomPreferenceStore
  @ObservationIgnored @Dependency(\.gmailDispositionClient) var dispositionClient
  public let dispositionQueue: GmailDispositionQueue
  @ObservationIgnored @Dependency(\.gmailReadStateClient) var readStateClient
  @ObservationIgnored @Dependency(\.findReferralHandoffClient) var findReferralClient
  @ObservationIgnored @Dependency(\.uuid) var uuid
  @ObservationIgnored @CockpitFetch public var content = ContentPieceReaderRequest.Value()
  @ObservationIgnored @CockpitFetch public var pendingFindContent = PendingFindForContentPieceRequest.Value()
  @ObservationIgnored @CockpitFetch public var readerTeaching = ReaderTeachingClaimRequest.Value()
  @ObservationIgnored @CockpitFetch public var matchedPersonalKnowledge = MatchedPersonalKnowledgeClaimRequest.Value()
  public let contentPieceID: ContentPiece.ID
  public internal(set) var messageInfo: MessageInfo?
  public internal(set) var routingResolution: CurationRoutingResolution?
  public internal(set) var isTransactionalCorrection = false
  public internal(set) var mailMessageURL: URL?
  public internal(set) var webVersionURL: URL?
  public var browser: BrowserModel?
  public var errorMessage: String?
  public var teachingReason = ""
  public var teachingStage: ReaderTeachingStage?
  public private(set) var isSendingToYesChef = false
  public var isReviewingTeaching = false
  public var teachingProviderDescription: String?
  public internal(set) var emailSeriesKey: String?
  public internal(set) var emailZoomAdjustmentStep = 0
  public internal(set) var isEmailZoomPreferenceLoaded = false
  var preparedKeptPage: PreparedKeptPage?
  public internal(set) var markUpRun: ArticleMarkUp?
  public internal(set) var marks: [ArticleMark] = []
  public var showsSkippedMarks = false
  public internal(set) var markCard: MarkCard?
  public internal(set) var markFocus: MarkFocus?
  /// The text of a Hand Off, shown before it's shared.
  public var chatShare: FindChatShare?
  @ObservationIgnored let markUpRuns: MarkUpRuns

  public init(
    contentPieceID: ContentPiece.ID,
    matchedPersonalKnowledgeClaimID: PersonalKnowledgeClaim.ID? = nil,
    dispositionQueue: GmailDispositionQueue = .shared, markUpRuns: MarkUpRuns = .shared
  ) {
    self.markUpRuns = markUpRuns
    self.contentPieceID = contentPieceID
    self.dispositionQueue = dispositionQueue
    _content = CockpitFetch(wrappedValue: .init(), ContentPieceReaderRequest(contentPieceID: contentPieceID))
    _pendingFindContent = CockpitFetch(
      wrappedValue: .init(), PendingFindForContentPieceRequest(contentPieceID: contentPieceID))
    _readerTeaching = CockpitFetch(
      wrappedValue: .init(), ReaderTeachingClaimRequest(contentPieceID: contentPieceID)
    )
    _matchedPersonalKnowledge = CockpitFetch(
      wrappedValue: .init(),
      MatchedPersonalKnowledgeClaimRequest(claimID: matchedPersonalKnowledgeClaimID)
    )
  }

  public var row: ContentPieceReaderRequest.Row? { content.row }
  public var readerTaughtClaim: PersonalKnowledgeRequest.Row? { readerTeaching.claim }
  public var matchedClaim: PersonalKnowledgeRequest.Row? { matchedPersonalKnowledge.claim }

  func setSendingToYesChef(_ value: Bool) { isSendingToYesChef = value }

  public var bodyPresentation: ReaderBodyPresentation { readerBodyPresentation(for: row, keptPage: keptPageBody) }

  /// In V1 an email ContentPiece is a Gmail message, so the Reader offers a source disposition only
  /// for these. Other transports have no provider disposition yet.
  public var isGmailSource: Bool { row?.kind == .email }

  func run(_ operation: @escaping @Sendable (Database) throws -> Void) async {
    do {
      try await database.write { db in try operation(db) }
      try await $content.load()
      errorMessage = nil
    } catch is CancellationError {
    } catch {
      errorMessage = error.localizedDescription
    }
  }
}

extension ContentPieceReaderModel {
  /// Archives the Gmail source of the piece being read, behind the disposition barrier.
  @discardableResult
  public func archiveSource() async -> Bool { await applyDisposition(.archive) }

  /// Trashes the Gmail source of the piece being read; reversible via `undoDisposition`.
  @discardableResult
  public func trashSource() async -> Bool { await applyDisposition(.trash) }

  /// Reverses the current disposition of the piece being read, if any.
  public func undoDisposition() async {
    guard let id = row?.id else { return }
    do {
      guard let entry = try await database.read({ db in
        try GmailDispositionOperations.activeDisposition(forContentPieceID: id, in: db)
      }) else { return }
      try await dispositionService.undo(entry, in: database)
      errorMessage = nil
    } catch is CancellationError {
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  private func applyDisposition(_ disposition: GmailSourceDisposition) async -> Bool {
    guard let id = row?.id else { return false }
    return dispositionQueue.submit(disposition, contentPieceIDs: [id]) != nil
  }

  private var dispositionService: GmailDispositionService {
    let date = now
    return GmailDispositionService(client: dispositionClient, now: { date })
  }

}

public enum ReaderTeachingStage: Identifiable, Equatable, Sendable {
  case proposal(PersonalKnowledgeProposal)

  public var id: String {
    switch self {
    case let .proposal(proposal): "reader-teaching-proposal-\(proposal.id.uuidString)"
    }
  }
}
