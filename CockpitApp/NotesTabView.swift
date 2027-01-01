import CockpitCore
import SwiftUI

/// Every note beside the Reader. Starting a note or opening the browser lives here, in words.
struct NotesTabView: View {
  @State private var model = NotesTabModel()
  @State private var showingNew = false
  @State private var editing: Note?
  @State private var isSearching = false
  @State private var columnWidth: CGFloat = .infinity

  /// Below this the two titles can't sit side by side in the toolbar, so Browse gets a row.
  private static let narrowColumn: CGFloat = 340

  var body: some View {
    @Bindable var tab = model
    @Bindable var notes = model.notes
    NavigationSplitView(preferredCompactColumn: compactColumnBinding) {
      List(selection: selectionBinding) {
        ForEach(notes.content.notes) { note in
          NoteRowView(note: note)
            .tag(note.id)
            .contextMenu {
              if note.linkURL != nil {
                Button("Open Link", systemImage: "link") { model.openLinkTapped(note) }
              }
              Button("Edit Words") { editing = note }
              Button("Delete", role: .destructive) { Task { await model.delete(note.id) } }
            }
            .swipeActions {
              Button("Delete", role: .destructive) { Task { await model.delete(note.id) } }
              Button("Edit") { editing = note }
            }
        }
      }
      .overlay {
        if notes.content.totalCount == 0 {
          ContentUnavailableView(
            "No Notes", systemImage: "note.text",
            description: Text("Highlight text in an email, or start a new note."))
        }
      }
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { columnWidth = $0 }
      .safeAreaInset(edge: .top, spacing: 0) {
        if isNarrow {
          Button("Browse", systemImage: "safari") { model.browseButtonTapped() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.bar)
        }
      }
      .navigationTitle("Notes")
      .searchable(text: $notes.search, isPresented: $isSearching)
      .task(id: notes.search) { await notes.searchChanged() }
      .onChange(of: notes.content) { Task { await model.refreshSelection() } }
      .toolbar {
        ToolbarItemGroup(placement: .topBarTrailing) {
          Button("New Note", systemImage: "square.and.pencil") { showingNew = true }
            .labelStyle(.titleAndIcon)
          if !isNarrow {
            Button("Browse", systemImage: "safari") { model.browseButtonTapped() }
              .labelStyle(.titleAndIcon)
          }
        }
      }
    } detail: {
      switch model.detail {
      case let .piece(id):
        ReaderView(contentPieceID: id)
          .id(id)
      case let .note(note):
        NoteDetailView(note: note, openPage: { model.openPageTapped(note) }, openLink: { model.openLinkTapped(note) })
      case nil:
        ContentUnavailableView("Select a Note", systemImage: "note.text")
      }
    }
    // Plain Delete archives mail in the Reader, so it stays off while Jon may be typing.
    .environment(\.suppressesReaderShortcuts, isSearching || showingNew || editing != nil || model.browser != nil)
    .sheet(isPresented: $showingNew) { NoteEditor(model: notes) }
    .sheet(item: $editing) { note in NoteEditor(model: notes, editing: note) }
    .fullScreenCover(item: $tab.browser) { BrowserView(model: $0) }
    .noteErrorAlert(model: notes)
    .task { await notes.searchChanged() }
  }

  private var isNarrow: Bool { columnWidth < Self.narrowColumn }

  private var selectionBinding: Binding<Note.ID?> {
    Binding(
      get: { model.selection },
      set: { id in Task { await model.select(id) } }
    )
  }

  private var compactColumnBinding: Binding<NavigationSplitViewColumn> {
    Binding(
      get: { model.preferredCompactColumn.navigationSplitViewColumn },
      set: { model.preferredCompactColumn = CompactNavigationColumn($0) }
    )
  }
}

/// A note whose piece isn't on this device, or that never had one.
struct NoteDetailView: View {
  let note: Note
  let openPage: () -> Void
  var openLink: () -> Void = {}

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        if let passage = note.passage { Text(passage).font(.body.italic()) }
        if let words = note.words { Text(words) }
        if let title = note.sourceTitle { Text(title).font(.headline) }
        if note.linkURL != nil { Button("Open Link", systemImage: "link", action: openLink) }
        Text(note.createdAt, format: .dateTime.year().month().day())
          .font(.caption).foregroundStyle(.secondary)
        if NotesTabModel.webAddress(note.sourceURL) != nil {
          Button("Open Page", systemImage: "safari", action: openPage)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding()
    }
    .navigationTitle("Note")
    .navigationBarTitleDisplayMode(.inline)
  }
}
