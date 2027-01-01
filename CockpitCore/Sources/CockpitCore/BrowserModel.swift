import Dependencies
import Foundation
import Observation
import SQLiteData

/// One session of Cockpit's browser. Opening or closing it changes nothing about the piece behind it:
/// no queue selection moves, so nothing that waits for Jon to leave a piece runs.
@MainActor
@Observable
public final class BrowserModel: Identifiable {
  public enum Sheet: Identifiable {
    case note(PageCapture)
    case find(PageCapture)
    case teach(ContentPieceReaderModel, passage: String?)

    public var id: String {
      switch self {
      case let .note(capture): "note-\(capture.id)"
      case let .find(capture): "find-\(capture.id)"
      case let .teach(reader, _): "teach-\(reader.contentPieceID)"
      }
    }
  }

  public struct Confirmation: Equatable, Sendable {
    public var message: String
    /// A Find made here that can still go to the New York list.
    public var findID: PendingFind.ID?
    public var findKind: String? = nil
    public var findName: String? = nil
    public var findPassage: String? = nil

    public init(
      message: String, findID: PendingFind.ID? = nil, findKind: String? = nil,
      findName: String? = nil, findPassage: String? = nil
    ) {
      self.message = message
      self.findID = findID
      self.findKind = findKind
      self.findName = findName
      self.findPassage = findPassage
    }

    /// The notice after Keep. A Find already sent somewhere offers no second send.
    public init(kept find: PendingFind?, passage: String?) {
      self.init(
        message: "Kept as a Find.", findID: find?.state == .confirmed ? find?.id : nil,
        findKind: find?.kind, findName: find?.name, findPassage: passage)
    }

    /// Send Place for the Find this notice is about, when it's offered for its kind.
    public var sendPlaceOffer: SendPlaceOffer {
      guard findID != nil, let findKind else { return .none }
      return SendPlaceOffer.offer(kind: findKind, state: .confirmed)
    }

    @MainActor public func makeSendPlace() -> SendPlaceModel? {
      guard let findID, sendPlaceOffer.isOffered else { return nil }
      return SendPlaceModel(subject: .init(findID: findID, name: findName ?? "", passage: findPassage))
    }
  }

  @ObservationIgnored @Dependency(\.defaultDatabase) var database
  @ObservationIgnored @Dependency(\.uuid) var uuid
  @ObservationIgnored @Dependency(\.date.now) var now
  @ObservationIgnored @Dependency(\.newYorkListClient) var newYorkListClient
  @ObservationIgnored @Dependency(\.newYorkListSender) var newYorkListSender
  /// Nil for Browse, which opens with nothing loaded.
  public let startURL: URL?
  /// Fixed when the browser opens, and kept however far Jon browses.
  public let excludesPassageFromExport: Bool
  public var sheet: Sheet?
  public var sendPlace: SendPlaceModel?
  public var confirmation: Confirmation?
  public var errorMessage: String?
  public internal(set) var isWorking = false

  public init(url: URL?, excludesPassageFromExport: Bool) {
    startURL = url
    self.excludesPassageFromExport = excludesPassageFromExport
  }

  /// App Transport Security blocks a cleartext load before the server can redirect it.
  public var loadURL: URL? {
    guard let startURL, startURL.scheme?.lowercased() == "http",
      var components = URLComponents(url: startURL, resolvingAgainstBaseURL: false)
    else { return startURL }
    components.scheme = "https"
    return components.url ?? startURL
  }

  /// The page on screen. While that is still the link that opened the browser, or nothing has loaded,
  /// Safari gets the link as Jon tapped it, not the upgraded one.
  public func safariURL(currentPage: URL?) -> URL? {
    guard let currentPage, currentPage != loadURL else { return startURL }
    return currentPage
  }

  public func sendToYesChef() async {
    guard let findID = confirmation?.findID else { return }
    isWorking = true
    defer { isWorking = false }
    errorMessage = nil
    let findListModel = withDependencies(from: self) { PendingFindListModel() }
    await findListModel.sendToYesChef(findID)
    if let error = findListModel.errorMessage {
      errorMessage = error
    } else {
      confirmation = Confirmation(message: "Sent to Yes Chef.", findID: nil)
    }
  }
}
