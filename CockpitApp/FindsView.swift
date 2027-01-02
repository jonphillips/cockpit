import CockpitCore
import SwiftUI

struct FindsView: View {
  @Bindable var model: PendingFindListModel
  @State private var chatInbox = FindChatInbox()

  var body: some View {
    NavigationSplitView(preferredCompactColumn: compactColumnBinding) {
      PendingFindListContent(model: model)
    } detail: {
      switch model.selectedDetail {
      case let .find(row):
        PendingFindDetailView(row: row, model: model)
      case let .reader(id):
        ReaderView(contentPieceID: id).id(model.selectedFindID)
      case nil:
        ContentUnavailableView("Select a Find", systemImage: "sparkle.magnifyingglass")
      }
    }
    .navigationSplitViewStyle(.balanced)
    .onChange(of: model.rows.map(\.id)) { model.clearSelectionIfNeeded() }
    .onChange(of: model.selectedFindID) { _, selection in
      model.preferredCompactColumn = selection == nil ? .sidebar : .detail
    }
    .alert(model.errorTitle, isPresented: Binding(
      get: { model.errorMessage != nil },
      set: { if !$0 { model.errorMessage = nil } }
    )) {
      Button("OK", role: .cancel) { model.errorMessage = nil }
    } message: {
      Text(model.errorMessage ?? "Please try again.")
    }
    .fullScreenCover(item: $model.browser) { BrowserView(model: $0) }
    .sheet(item: $model.chatShare) { FindChatShareSheet(share: $0) }
    .sheet(item: $model.sendPlace) { place in
      SendPlaceSheet(model: place) { await model.sendPlaceFinished() }
    }
    .task(id: model.showDismissed) {
      await model.load()
    }
    .task {
      await model.refreshHandoffState()
    }
    .task { await chatInbox.run() }
    .onChange(of: chatInbox.notice) { _, notice in
      guard let notice else { return }
      model.errorTitle = "Chat Answers"
      model.errorMessage = notice
    }
  }

  private var compactColumnBinding: Binding<NavigationSplitViewColumn> {
    Binding(
      get: { model.preferredCompactColumn.navigationSplitViewColumn },
      set: { model.preferredCompactColumn = CompactNavigationColumn($0) }
    )
  }
}

private struct PendingFindDetailView: View {
  let row: PendingFindListRequest.Row
  let model: PendingFindListModel

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        Text(row.name).font(.title2.weight(.semibold))
        Text(row.kind.capitalized).font(.subheadline).foregroundStyle(.secondary)
        if let passage = row.passage, passage.localizedCaseInsensitiveCompare(row.name) != .orderedSame {
          Text(passage).font(.body.italic())
        }
        if let linkURL = row.linkURL {
          Button(linkURL, systemImage: "link") { model.openLinkTapped(row) }
            .font(.callout)
            .lineLimit(2)
        }
        Text("\(row.title) · \(row.sourceLabel)").font(.caption).foregroundStyle(.secondary)
        Text(row.sortDate, format: .dateTime.year().month().day()).font(.caption).foregroundStyle(.secondary)
        if row.state == .pending || row.state == .confirmed {
          if RecipeCandidateKind.matches(row.kind) {
            Button("Send to Yes Chef", systemImage: "arrow.up.forward.app") {
              Task { await model.sendToYesChef(row.id) }
            }
            .disabled(model.sendingFindIDs.contains(row.id))
          }
          if model.sendPlaceOffer(for: row).isOffered {
            Button("Send Place…", systemImage: "mappin.and.ellipse") { model.sendPlaceTapped(row) }
          }
          Button("Send to New York List", systemImage: "list.bullet") {
            Task { await model.sendToNewYorkList(row.id) }
          }
          .disabled(model.sendingFindIDs.contains(row.id))
        }
        if let strand = model.strandedReferrals[row.id], case .unconsumed = strand {
          Button("Open Yes Chef Again", systemImage: "arrow.clockwise") {
            Task { await model.retryStrandedReferral(for: row.id) }
          }
        }
        Button("Search Google", systemImage: "magnifyingglass") { model.searchTapped(row) }
        Button("Open Page", systemImage: "safari") { model.openPageTapped(row) }
          .disabled(row.pageURL == nil)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding()
    }
    .navigationTitle("Find")
    .navigationBarTitleDisplayMode(.inline)
  }
}
