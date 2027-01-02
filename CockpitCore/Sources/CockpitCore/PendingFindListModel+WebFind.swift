import Foundation

extension PendingFindListModel {
  public enum SelectedDetail {
    case find(PendingFindListRequest.Row)
    case reader(ContentPiece.ID)
  }

  public var selectedDetail: SelectedDetail? {
    guard let row = rows.first(where: { $0.id == selectedFindID }) else { return nil }
    return row.isWebCaptureOnly ? .find(row) : .reader(row.contentPieceID)
  }

  public var needsDecisionRows: [PendingFindListRequest.Row] {
    rows.filter { $0.section == .needsDecision }
  }
  public var needsDecisionCount: Int { needsDecisionRows.count }
  public var savedRows: [PendingFindListRequest.Row] { rows.filter { $0.section == .saved } }
  public var resolvedRows: [PendingFindListRequest.Row] { rows.filter { $0.section == .resolved } }
  public var dismissedRows: [PendingFindListRequest.Row] { rows.filter { $0.section == .dismissed } }

  public func openPageTapped(_ row: PendingFindListRequest.Row) {
    open(row.pageURL, from: row)
  }

  public func openLinkTapped(_ row: PendingFindListRequest.Row) {
    open(row.linkURL, from: row)
  }

  public func searchTapped(_ row: PendingFindListRequest.Row) {
    open(FindSearch.url(name: row.name, kind: row.kind)?.absoluteString, from: row)
  }

  private func open(_ address: String?, from row: PendingFindListRequest.Row) {
    guard let url = NotesTabModel.webAddress(address) else { return }
    browser = BrowserModel(url: url, excludesPassageFromExport: row.mayBePrivatePage)
  }

  public func sendPlaceOffer(for row: PendingFindListRequest.Row) -> SendPlaceOffer {
    SendPlaceOffer.offer(kind: row.kind, state: row.state)
  }

  public func sendPlaceTapped(_ row: PendingFindListRequest.Row) {
    guard sendPlaceOffer(for: row).isOffered else { return }
    sendPlace = SendPlaceModel(subject: .init(findID: row.id, name: row.name, passage: row.passage))
  }

  /// The share sheet finished, so the Find may have changed state.
  public func sendPlaceFinished() async {
    sendPlace = nil
    await load()
  }
}
