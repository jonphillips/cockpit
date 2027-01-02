import Foundation
import SQLiteData

public struct PendingFindListRequest: CockpitFetchKeyRequest {
  @Selection
  struct SelectedFind: Equatable, Identifiable, Sendable {
    let id: PendingFind.ID
    let contentPieceID: ContentPiece.ID
    let title: String
    let publisher: String
    let kind: String
    let name: String
    let descriptor: String
    let rationale: String
    let state: PendingFindState
    let sourceURL: String?
    let publishedAt: Date?
    let createdAt: Date
    let emailTreatment: EmailTreatment?
    let pageURL: String?
  }

  public struct Row: Equatable, Identifiable, Sendable {
    public let id: PendingFind.ID
    public let contentPieceID: ContentPiece.ID
    public let title: String
    public let sourceLabel: String
    public let kind: String
    public let name: String
    public let descriptor: String
    public let rationale: String
    public let state: PendingFindState
    public let sourceURL: String?
    public let publishedAt: Date?
    public let createdAt: Date
    public let section: Section
    public let isWebCaptureOnly: Bool
    public let passage: String?
    public let linkURL: String?
    public let pageURL: String?
    public let mayBePrivatePage: Bool

    public var sortDate: Date { publishedAt ?? createdAt }

    init(selection: SelectedFind, sourceLabel: String, isOffer: Bool, isOnToday: Bool,
      passage: String?, linkURL: String?, isWebCaptureOnly: Bool, mayBePrivatePage: Bool) {
      id = selection.id
      contentPieceID = selection.contentPieceID
      title = selection.title
      self.sourceLabel = sourceLabel
      kind = selection.kind
      name = selection.name
      descriptor = selection.descriptor
      rationale = selection.rationale
      state = selection.state
      sourceURL = selection.sourceURL
      publishedAt = selection.publishedAt
      createdAt = selection.createdAt
      self.isWebCaptureOnly = isWebCaptureOnly
      self.passage = passage?.trimmedNonEmpty ?? selection.descriptor.trimmedNonEmpty
      self.linkURL = linkURL
      pageURL = selection.pageURL
      self.mayBePrivatePage = mayBePrivatePage
      if selection.state == .pending, isOffer, !isOnToday {
        section = .dismissed
      } else {
        switch selection.state {
        case .pending: section = .needsDecision
        case .confirmed, .referred: section = .saved
        case .handedOff, .declined, .onErrandList: section = .resolved
        case .dismissed: section = .dismissed
        }
      }
    }
  }

  public enum Section: Int, Equatable, Sendable {
    case needsDecision
    case saved
    case resolved
    case dismissed
  }

  /// A chat's answer waiting under its Find (From Chat).
  public struct ChatAnswer: Equatable, Identifiable, Sendable {
    public let findID: PendingFind.ID
    public let findName: String
    public let kind: String
    public let how: FindChatHow
    public let shop: String
    public let address: String?
    public let url: String?
    public let price: String?
    public let stagedAt: Date
    public var id: PendingFind.ID { findID }
  }

  public struct Value: Equatable, Sendable {
    public var rows: [Row] = []
    public var chatAnswers: [ChatAnswer] = []
    public init() {}
  }

  public var showDismissed: Bool

  public init(showDismissed: Bool = false) {
    self.showDismissed = showDismissed
  }

}
