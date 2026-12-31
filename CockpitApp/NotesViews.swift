import CockpitCore
import SwiftUI

struct NotesListView: View {
  @State var model: NotesModel
  var source = NoteSource()
  @State private var showingNew = false
  @State private var editing: Note?
  @State private var piece: UUID?

  var body: some View {
    @Bindable var model = model
    List {
      ForEach(model.content.notes) { note in
        VStack(alignment: .leading, spacing: 8) {
          if let passage = note.passage { Text(passage).font(.body.italic()) }
          if let words = note.words { Text(words) }
          if let title = note.sourceTitle { Text(title).font(.caption).foregroundStyle(.secondary) }
          if let id = note.contentPieceID, model.content.availablePieces.contains(id) {
            Button("Open Piece") { piece = id }
          }
        }
        .contextMenu {
          Button("Edit Words") { editing = note }
          Button("Delete", role: .destructive) { Task { await model.delete(note.id) } }
        }
        .swipeActions {
          Button("Delete", role: .destructive) { Task { await model.delete(note.id) } }
          Button("Edit") { editing = note }
        }
      }
    }
    .navigationTitle(model.pieceID == nil ? "All Notes" : "Piece Notes")
    .searchable(text: $model.search)
    .task(id: model.search) { await model.searchChanged() }
    .toolbar { Button("New Note", systemImage: "plus") { showingNew = true } }
    .sheet(isPresented: $showingNew) { NoteEditor(model: model, source: source) }
    .sheet(item: $editing) { note in NoteEditor(model: model, editing: note) }
    .navigationDestination(item: $piece) { ReaderView(contentPieceID: $0) }
    .alert("Couldn't Update Note", isPresented: Binding(
      get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } }
    )) { Button("OK") { model.errorMessage = nil } } message: { Text(model.errorMessage ?? "") }
  }
}

struct NoteEditor: View {
  @Environment(\.dismiss) private var dismiss
  let model: NotesModel
  var source = NoteSource()
  var passage: String? = nil
  var editing: Note? = nil
  @State private var words = ""

  var body: some View {
    NavigationStack {
      Form {
        if let passage = editing?.passage ?? passage { Section("Passage") { Text(passage) } }
        Section("Your words") { TextField("Add a note", text: $words, axis: .vertical).lineLimit(2...8) }
        if let error = model.errorMessage { Text(error).foregroundStyle(.red) }
      }
      .navigationTitle(editing == nil ? "Add Note" : "Edit Note")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            Task {
              if let editing {
                await model.edit(editing.id, words: words)
                if model.errorMessage == nil { dismiss() }
              } else if await model.add(passage: passage, words: words, source: source) { dismiss() }
            }
          }
          .disabled(NoteText(passage: editing?.passage ?? passage, words: words) == nil)
        }
      }
      .onAppear { words = editing?.words ?? ""; model.errorMessage = nil }
    }
  }
}

struct KeepFindEditor: View {
  @Environment(\.dismiss) private var dismiss
  let model: NotesModel
  let source: NoteSource
  let passage: String
  @State var name: String
  @State private var kind = "product"

  var body: some View {
    NavigationStack {
      Form {
        TextField("Name", text: $name)
        TextField("Kind", text: $kind)
        Section("Passage") { Text(passage) }
        if let error = model.errorMessage { Text(error).foregroundStyle(.red) }
      }
      .navigationTitle("Keep as Find")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Keep") {
            Task {
              if await model.keepFind(name: name, kind: kind, passage: passage, source: source) { dismiss() }
            }
          }
          .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            kind.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }
  }
}

