import CockpitCore
import SwiftUI

struct ContentPieceListView: View {
  let destination: ContentPieceListModel.Destination
  @State private var model = ContentPieceListModel()
  @State private var showingNotes = false
  @State private var selectedContentPieceID: ContentPiece.ID?

  private var title: String { destination.rawValue }

  var body: some View {
    @Bindable var model = model
    NavigationSplitView(preferredCompactColumn: compactColumnBinding) {
      List(selection: $selectedContentPieceID) {
        ForEach(model.rows) { row in
          ContentPieceRowView(row: row)
            .tag(row.id)
            .swipeActions {
              Button("Remove", systemImage: "minus.circle", role: .destructive) {
                Task { await removeButtonTapped(row) }
              }
            }
        }
      }
      .overlay {
        if model.rows.isEmpty {
          ContentUnavailableView(
            "Nothing in \(title)", systemImage: destination == .later ? "clock" : "books.vertical",
            description: Text(destination == .later
              ? "Save a piece when you want to return to it."
              : "Add a piece to keep it in your Library."))
        }
      }
      .navigationTitle(title)
      .toolbar {
        if destination == .library {
          Button("Browse", systemImage: "safari") { model.browseButtonTapped() }
          Button("All Notes", systemImage: "note.text") { showingNotes = true }
        }
      }
      .sheet(isPresented: $showingNotes) {
        NavigationStack {
          NotesListView(model: NotesModel())
            .toolbar { Button("Done") { showingNotes = false } }
        }
      }
    } detail: {
      if let selectedContentPieceID {
        ReaderView(contentPieceID: selectedContentPieceID)
          .id(selectedContentPieceID)
      } else {
        ContentUnavailableView("Select a Piece", systemImage: "doc.text")
      }
    }
    .environment(\.suppressesReaderShortcuts, showingNotes || model.browser != nil)
    .fullScreenCover(item: $model.browser) { BrowserView(model: $0) }
    .task { await loadDestination() }
  }

  private var compactColumnBinding: Binding<NavigationSplitViewColumn> {
    Binding(
      get: { model.preferredCompactColumn.navigationSplitViewColumn },
      set: { model.preferredCompactColumn = CompactNavigationColumn($0) }
    )
  }

  private func loadDestination() async {
    model.destination = destination
    try? await model.$content.load()
  }

  private func removeButtonTapped(_ row: ContentPieceListRequest.Row) async {
    if selectedContentPieceID == row.id {
      selectedContentPieceID = nil
    }
    await model.removeFromCurrentDestination(row)
  }
}
