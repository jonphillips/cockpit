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
      if let linkURL = note.linkURL { Label(linkURL, systemImage: "link").font(.caption).foregroundStyle(.secondary) }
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
  var links: [URL] = []
  var initialWords = ""
  /// Read inside the body, so the editor follows its model.
  let errorMessage: () -> String?
  var appeared: () -> Void = {}
  let save: (String, String?) async -> Bool
  @State private var words = ""
  @State private var selectedLink = ""
  @FocusState private var isWordsFocused: Bool

  var body: some View {
    NavigationStack {
      Form {
        if let passage { Section("Passage") { Text(passage) } }
        if !links.isEmpty {
          Section("Link") {
            Picker("Link", selection: $selectedLink) {
              Text("No link").tag("")
              ForEach(links, id: \.absoluteString) { url in Text(url.absoluteString).tag(url.absoluteString) }
            }
          }
        }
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
            Task { if await save(words, selectedLink.isEmpty ? nil : selectedLink) { dismiss() } }
          }
          .disabled(NoteText(passage: passage, words: words) == nil)
        }
      }
      .onAppear {
        words = initialWords
        selectedLink = links.first?.absoluteString ?? ""
        appeared()
        isWordsFocused = true
      }
    }
  }
}

extension NoteEditor {
  init(model: NotesModel, source: NoteSource = .init(), passage: String? = nil, editing: Note? = nil) {
    self.init(
      title: editing == nil ? "Add Note" : "Edit Note", passage: editing?.passage ?? passage,
      initialWords: editing?.words ?? "", errorMessage: { model.errorMessage },
      appeared: { model.errorMessage = nil }
    ) { words, _ in
      guard let editing else { return await model.add(passage: passage, words: words, source: source) }
      await model.edit(editing.id, words: words)
      return model.errorMessage == nil
    }
  }
}

struct KeepFindEditor: View {
  @Environment(\.dismiss) private var dismiss
  let passage: String?
  var links: [URL] = []
  let errorMessage: () -> String?
  var footer: String?
  let save: (_ name: String, _ kind: String, _ linkURL: String?) async -> Bool
  @State private var name: String
  @State private var kind = ""
  @State private var selectedLink = ""

  init(
    passage: String?, name: String, errorMessage: @escaping () -> String?, footer: String? = nil,
    links: [URL] = [], save: @escaping (_ name: String, _ kind: String, _ linkURL: String?) async -> Bool
  ) {
    self.passage = passage
    self.errorMessage = errorMessage
    self.footer = footer
    self.links = links
    self.save = save
    _name = State(initialValue: name)
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("Name", text: $name)
          Picker("Kind", selection: $kind) {
            Text("Choose a kind").tag("")
            Text("Product").tag("product")
            Text("Place").tag("place")
            Text("Recipe").tag("recipe")
            Text("Other").tag("other")
          }
          if !links.isEmpty {
            Picker("Link", selection: $selectedLink) {
              Text("No link").tag("")
              ForEach(links, id: \.absoluteString) { url in Text(url.absoluteString).tag(url.absoluteString) }
            }
          }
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
            Task { if await save(name, kind, selectedLink.isEmpty ? nil : selectedLink) { dismiss() } }
          }
          .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            kind.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
      .onAppear { selectedLink = links.first?.absoluteString ?? "" }
    }
  }
}
