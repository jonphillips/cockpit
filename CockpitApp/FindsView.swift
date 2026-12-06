import CockpitCore
import SwiftUI

struct FindsView: View {
  @Bindable var model: PendingFindListModel

  var body: some View {
    NavigationSplitView(preferredCompactColumn: compactColumnBinding) {
      PendingFindListContent(model: model)
    } detail: {
      if let selectedFind = model.rows.first(where: { $0.id == model.selectedFindID }) {
        ReaderView(contentPieceID: selectedFind.contentPieceID)
          .id(selectedFind.id)
      } else {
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
    .task(id: model.showDismissed) {
      await model.load()
    }
    .task {
      await model.refreshHandoffState()
    }
  }

  private var compactColumnBinding: Binding<NavigationSplitViewColumn> {
    Binding(
      get: { model.preferredCompactColumn.navigationSplitViewColumn },
      set: { model.preferredCompactColumn = CompactNavigationColumn($0) }
    )
  }
}
