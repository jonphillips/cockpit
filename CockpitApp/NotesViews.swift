import CockpitCore
import SwiftUI

/// The notes on one piece, in a sheet. Jon is already in the piece, so there's no search and no way
/// to open it.
struct NotesListView: View {
  @State var model: NotesModel
  var source = NoteSource()
  let done: () -> Void
  @State private var showingNew = false
  @State private var editing: Note?

  var body: some View {
    List {
      ForEach(model.content.notes) { note in
        NoteRowView(note: note)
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
    .overlay {
      if model.content.notes.isEmpty {
        ContentUnavailableView(
          "No Notes", systemImage: "note.text",
          description: Text("Add a note on this piece, or highlight text to note a passage."))
      }
    }
    .navigationTitle("Notes")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarLeading) {
        Button("New Note", systemImage: "plus") { showingNew = true }
      }
      ToolbarItem(placement: .confirmationAction) { Button("Done", action: done) }
    }
    .sheet(isPresented: $showingNew) { NoteEditor(model: model, source: source) }
    .sheet(item: $editing) { note in NoteEditor(model: model, editing: note) }
    .noteErrorAlert(model: model)
  }
}

struct NoteRowView: View {
  let note: Note

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if let passage = note.passage { Text(passage).font(.body.italic()) }
      if let words = note.words { Text(words) }
      if let title = note.sourceTitle { Text(title).font(.caption).foregroundStyle(.secondary) }
    }
  }
}

extension View {
  func noteErrorAlert(model: NotesModel) -> some View {
    alert("Couldn't Update Note", isPresented: Binding(
      get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } }
    )) { Button("OK") { model.errorMessage = nil } } message: { Text(model.errorMessage ?? "") }
  }
}

struct NoteEditor: View {
  @Environment(\.dismiss) private var dismiss
  let title: String
  var passage: String?
  var initialWords = ""
  /// Read inside the body, so the editor follows its model.
  let errorMessage: () -> String?
  var appeared: () -> Void = {}
  let save: (String) async -> Bool
  @State private var words = ""
  @FocusState private var isWordsFocused: Bool

  var body: some View {
    NavigationStack {
      Form {
        if let passage { Section("Passage") { Text(passage) } }
        Section("Your words") {
          TextField("Add a note", text: $words, axis: .vertical).lineLimit(2...8)
            .focused($isWordsFocused)
        }
        if let error = errorMessage() { Text(error).foregroundStyle(.red) }
      }
      .navigationTitle(title)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            Task { if await save(words) { dismiss() } }
          }
          .disabled(NoteText(passage: passage, words: words) == nil)
        }
      }
      .onAppear { words = initialWords; appeared(); isWordsFocused = true }
    }
  }
}

extension NoteEditor {
  init(model: NotesModel, source: NoteSource = .init(), passage: String? = nil, editing: Note? = nil) {
    self.init(
      title: editing == nil ? "Add Note" : "Edit Note", passage: editing?.passage ?? passage,
      initialWords: editing?.words ?? "", errorMessage: { model.errorMessage },
      appeared: { model.errorMessage = nil }
    ) { words in
      guard let editing else { return await model.add(passage: passage, words: words, source: source) }
      await model.edit(editing.id, words: words)
      return model.errorMessage == nil
    }
  }
}

struct KeepFindEditor: View {
  @Environment(\.dismiss) private var dismiss
  let passage: String?
  let errorMessage: () -> String?
  var footer: String?
  let save: (_ name: String, _ kind: String) async -> Bool
  @State private var name: String
  @State private var kind = "product"

  init(
    passage: String?, name: String, errorMessage: @escaping () -> String?, footer: String? = nil,
    save: @escaping (_ name: String, _ kind: String) async -> Bool
  ) {
    self.passage = passage
    self.errorMessage = errorMessage
    self.footer = footer
    self.save = save
    _name = State(initialValue: name)
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("Name", text: $name)
          TextField("Kind", text: $kind)
        } footer: {
          if let footer { Text(footer) }
        }
        if let passage { Section("Passage") { Text(passage) } }
        if let error = errorMessage() { Text(error).foregroundStyle(.red) }
      }
      .navigationTitle("Keep as Find")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Keep") {
            Task { if await save(name, kind) { dismiss() } }
          }
          .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            kind.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }
  }
}
