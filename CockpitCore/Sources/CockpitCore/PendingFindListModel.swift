import Observation
import Dependencies
import Foundation
import SQLiteData

@MainActor
@Observable
public final class PendingFindListModel {
  @ObservationIgnored @Dependency(\.newYorkListClient) private var newYorkClient
  @ObservationIgnored @Dependency(\.newYorkListSender) private var newYorkSender
  @ObservationIgnored @Dependency(\.defaultDatabase) var database
  @ObservationIgnored @Dependency(\.gmailDispositionClient) private var dispositionClient
  @ObservationIgnored @Dependency(\.findReferralHandoffClient) private var findReferralClient
  @ObservationIgnored @Dependency(\.date.now) var now
  @ObservationIgnored @Dependency(\.uuid) private var uuid
  @ObservationIgnored @CockpitFetch(PendingFindListRequest()) public var content = .init()
  public private(set) var showDismissed = false
  public var selectedFindID: PendingFind.ID?
  public internal(set) var undoBatch: [PendingFind.ID]?
  public var preferredCompactColumn: CompactNavigationColumn = .sidebar
  public var errorMessage: String?
  public var errorTitle = "Couldn't Send Find"
  public var browser: BrowserModel?
  public var sendPlace: SendPlaceModel?
  public var chatShare: FindChatShare?
  public private(set) var sendingFindIDs: Set<PendingFind.ID> = []
  public private(set) var strandedReferrals: [PendingFind.ID: FindReferralStrand] = [:]
  private var isRefreshingHandoff = false

  public init() {}

  public var rows: [PendingFindListRequest.Row] { content.rows }
  @discardableResult
  public func load() async -> Bool {
    do {
      _ = try await $content.load(PendingFindListRequest(showDismissed: showDismissed))
      clearSelectionIfNeeded()
      return true
    } catch is CancellationError {
      return false
    } catch {
      errorTitle = "Couldn't Load Finds"
      errorMessage = error.localizedDescription
      return false
    }
  }

  public func setShowDismissed(_ show: Bool) {
    showDismissed = show
  }

  public func select(_ id: PendingFind.ID?) { selectedFindID = id }

  public func clearSelectionIfNeeded() {
    if let selectedFindID, !rows.contains(where: { $0.id == selectedFindID }) {
      self.selectedFindID = nil
    }
  }

  public func confirm(_ id: PendingFind.ID) async {
    undoBatch = nil
    errorMessage = nil
    do {
      guard let pieceID = try await database.read({ db in
        try PendingFind.find(id).fetchOne(db)?.contentPieceID
      }) else { return }
      let dispositionDate = now
      try await database.write { db in try PendingFindOperations.confirm(id, in: db) }
      await load()
      _ = try? await GmailDispositionPolicyService(client: dispositionClient, now: { dispositionDate })
        .applyEnabledPolicies(forContentPieceID: pieceID, in: database)
    } catch is CancellationError {
    } catch {
      errorTitle = "Couldn't Save Find"
      errorMessage = error.localizedDescription
    }
  }

  public func dismiss(_ id: PendingFind.ID) async {
    undoBatch = nil
    await update(id, state: .dismissed)
  }

  public func sendToYesChef(_ id: PendingFind.ID) async {
    guard beginSending(id) else { return }
    defer { endSending(id) }
    undoBatch = nil
    errorTitle = "Couldn't Send Find"
    do {
      let sentAt = now
      let makeUUID = uuid
      let result = try await FindReferralSendingService(
        database: database, handoffClient: findReferralClient,
        now: { sentAt }, uuid: { makeUUID() }
      ).send(findID: id)
      let loaded = await load()
      if !result.opened {
        errorTitle = "Couldn't Send Find"
        errorMessage = FindReferralHandoffError.yesChefUnavailable.localizedDescription
      } else if loaded {
        errorMessage = nil
      }
      if result.opened && result.dispositionPolicyMatches {
        _ = try? await GmailDispositionPolicyService(client: dispositionClient, now: { sentAt })
          .applyEnabledPolicies(forContentPieceID: result.contentPieceID, in: database)
      }
    } catch is CancellationError {
    } catch {
      errorTitle = "Couldn't Send Find"
      errorMessage = error.localizedDescription
    }
  }

  private func update(_ id: PendingFind.ID, state: PendingFindState) async {
    undoBatch = nil
    errorMessage = nil
    do {
      try await database.write { db in
        switch state {
        case .confirmed: try PendingFindOperations.confirm(id, in: db)
        case .dismissed: try PendingFindOperations.dismiss(id, in: db)
        case .pending, .referred, .handedOff, .declined, .onErrandList: break
        }
      }
      _ = await load()
    } catch is CancellationError {
    } catch {
      errorTitle = "Couldn't Update Find"
      errorMessage = error.localizedDescription
    }
  }

  func beginSending(_ id: PendingFind.ID) -> Bool {
    sendingFindIDs.insert(id).inserted
  }

  func endSending(_ id: PendingFind.ID) {
    sendingFindIDs.remove(id)
  }
}

extension PendingFindListModel {
  public func refreshHandoffState() async {
    guard !isRefreshingHandoff else { return }
    isRefreshingHandoff = true
    defer { isRefreshingHandoff = false }
    do {
      let scan = try await findReferralClient.listVerdicts()
      for verdict in scan.verdicts {
        let resolvedAt = now
        let resolution = try await database.write { db in
          try FindReferralOperations.resolve(verdict, at: resolvedAt, in: db)
        }
        switch resolution {
        case .missingLog:
          FindHandoffLog.record("Discarding a verdict with no local referral log: \(verdict.referralID)")
        case .missingFind:
          FindHandoffLog.record("Resolved a verdict whose Find no longer exists: \(verdict.referralID)")
        case .alreadyResolved:
          if verdict.outcomes.contains(where: { if case .admitted = $0 { true } else { false } }) {
            FindHandoffLog.record("Ignored a duplicate admitted verdict for referral: \(verdict.referralID)")
          }
        case .applied:
          break
        }
        _ = try await findReferralClient.deleteVerdict(verdict.referralID)
      }

      let mailboxReferralIDs = try await findReferralClient.unconsumedReferralIDs()
      let unresolved = try await database.read { db in
        try FindReferralOperations.unresolved(in: db)
      }
      strandedReferrals = Dictionary(
        unresolved.compactMap { referral in
          if scan.unreadableReferralIDs.contains(referral.id) {
            return (referral.pendingFindID, FindReferralStrand.unreadableReply(referral.id))
          }
          return mailboxReferralIDs.contains(referral.id)
            ? (referral.pendingFindID, FindReferralStrand.unconsumed(referral.id)) : nil
        }, uniquingKeysWith: { _, latest in latest })
      if await load() { errorMessage = nil }
    } catch is CancellationError {
    } catch {
      errorTitle = "Couldn't Check Find Replies"
      errorMessage = error.localizedDescription
    }
  }

  public func retryStrandedReferral(for findID: PendingFind.ID) async {
    guard case let .unconsumed(referralID)? = strandedReferrals[findID] else { return }
    guard await findReferralClient.openReferral(referralID) else {
      errorTitle = "Couldn't Send Find"
      errorMessage = FindReferralHandoffError.yesChefUnavailable.localizedDescription
      return
    }
    strandedReferrals[findID] = nil
  }

  public func returnStrandedReferralToConfirmed(for findID: PendingFind.ID) async {
    undoBatch = nil
    guard let strand = strandedReferrals[findID] else { return }
    do {
      let referralID: UUID
      let removed: Bool
      switch strand {
      case let .unconsumed(id):
        referralID = id
        removed = try await findReferralClient.deleteReferral(id)
      case let .unreadableReply(id):
        referralID = id
        removed = try await findReferralClient.deleteVerdict(id)
      }
      guard removed else {
        errorTitle = "Waiting for Yes Chef"
        errorMessage = "Yes Chef has this referral. Cockpit will keep waiting for its reply."
        return
      }
      let returnedAt = now
      _ = try await database.write { db in
        try FindReferralOperations.returnToConfirmed(
          referralID: referralID, at: returnedAt, in: db
        )
      }
      strandedReferrals[findID] = nil
      await load()
    } catch is CancellationError {
    } catch {
      errorTitle = "Couldn't Return Find to Confirmed"
      errorMessage = error.localizedDescription
    }
  }
}

public enum FindReferralStrand: Equatable, Sendable {
  case unconsumed(UUID)
  case unreadableReply(UUID)

  public var referralID: UUID {
    switch self {
    case let .unconsumed(id), let .unreadableReply(id): id
    }
  }
}

extension PendingFindListModel {
  public func sendToNewYorkList(_ id: UUID) async {
    guard beginSending(id) else { return }
    defer { endSending(id) }
    do {
      try await newYorkSender.send(id, client: newYorkClient, database: database)
      errorMessage = nil
    } catch {
      errorTitle = "Couldn't Send Find"
      errorMessage = error.localizedDescription
    }
  }
}
