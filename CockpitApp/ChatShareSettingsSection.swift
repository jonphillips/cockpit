import CockpitCore
import SwiftUI

/// Keeps this device's chat export current while sharing is on, and hands the model to Settings.
struct ChatShareLifecycle: ViewModifier {
  @State private var model = ChatShareModel()
  @Environment(\.scenePhase) private var scenePhase

  func body(content: Content) -> some View {
    content
      .environment(model)
      .task { await model.foreground() }
      .onChange(of: scenePhase) { _, phase in
        switch phase {
        case .active:
          Task { await model.foreground() }
        case .background:
          // Starts the export's background task before this callback returns.
          Task.immediate { await model.background() }
        case .inactive:
          break
        @unknown default:
          break
        }
      }
  }
}

struct ChatShareSettingsSection: View {
  @Environment(ChatShareModel.self) private var model

  var body: some View {
    Section {
      Toggle(
        "Share with chat assistants",
        isOn: Binding(
          get: { model.isEnabled },
          set: { on in Task.immediate { await model.setEnabled(on) } }))
      if model.isEnabled {
        if let date = model.lastExportDate {
          LabeledContent("Last export", value: date.formatted(date: .abbreviated, time: .shortened))
        }
        if let size = model.lastExportSize {
          LabeledContent("Size", value: ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
        }
        Button {
          Task { await model.refresh() }
        } label: {
          if model.isRefreshing { ProgressView("Refreshing…") } else { Text("Refresh") }
        }
        .disabled(model.isRefreshing)
      }
      if let error = model.errorMessage {
        Text(error).font(.caption).foregroundStyle(.red)
      }
    } footer: {
      Text("Lets Claude and ChatGPT on your Mac read your notes, kept Finds and what you've taught Cockpit. They can't change anything. Passages from personal and transactional mail, senders and addresses stay here. Turning it off removes this device's export.")
    }
  }
}
