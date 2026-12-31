import CockpitCore
import SwiftUI

struct NewYorkListSettings: View {
  @State private var model = NewYorkListSettingsModel()

  var body: some View {
    Form {
      if model.lists.isEmpty {
        Button("Choose Reminders List") { Task { await model.loadLists() } }
      } else {
        Picker("New York list", selection: Binding(get: { model.selected }, set: { model.select($0) })) {
          Text("None").tag(nil as String?)
          ForEach(model.lists) { list in Text(list.title).tag(Optional(list.id)) }
        }
      }
      if let error = model.errorMessage { Text(error).foregroundStyle(.red) }
    }
    .navigationTitle("New York list")
    .onAppear { model.appeared() }
  }
}

struct NewYorkListSettingsLink: View {
  var body: some View {
    NavigationLink {
      NewYorkListSettings()
    } label: {
      Label("New York list", systemImage: "list.bullet")
    }
  }
}
