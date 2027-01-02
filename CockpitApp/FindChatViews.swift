import CockpitCore
import SwiftUI

/// The text going to a chat, shown before it leaves, with share and copy.
struct FindChatShareSheet: View {
  let share: FindChatShare
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      ScrollView {
        Text(share.text)
          .font(.footnote.monospaced())
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding()
      }
      .navigationTitle("Hand Off \(share.count) \(share.count == 1 ? "Find" : "Finds")")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
        ToolbarItem(placement: .primaryAction) {
          ShareLink(item: share.text) { Label("Share", systemImage: "square.and.arrow.up") }
        }
        ToolbarItem(placement: .primaryAction) {
          Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = share.text }
        }
      }
    }
    .presentationDetents([.medium, .large])
  }
}

/// From Chat: each answer under its Find, for Jon to accept or dismiss.
struct FindChatAnswerSection: View {
  let model: PendingFindListModel

  var body: some View {
    if !model.chatAnswers.isEmpty {
      Section {
        ForEach(model.chatAnswers) { answer in
          VStack(alignment: .leading, spacing: 6) {
            Text(answer.findName).font(.headline)
            Text(answer.how.rawValue.capitalized)
              .font(.caption.weight(.semibold))
              .foregroundStyle(answer.how == .aGuess ? .orange : .green)
            Text(answer.shop)
            if let address = answer.address { Text(address).font(.callout).foregroundStyle(.secondary) }
            if let price = answer.price { Text(price).font(.callout) }
            if let url = answer.url.flatMap({ URL(string: $0) }) {
              Link(url.host ?? url.absoluteString, destination: url).font(.callout)
            }
            HStack {
              Button("Accept", systemImage: "checkmark") { Task { await model.acceptChatAnswer(answer.findID, stagedAt: answer.stagedAt) } }
                .buttonStyle(.borderedProminent)
              Button("Dismiss", systemImage: "xmark", role: .destructive) {
                Task { await model.dismissChatAnswer(answer.findID, stagedAt: answer.stagedAt) }
              }
              .buttonStyle(.bordered)
            }
            .controlSize(.small)
          }
          .padding(.vertical, 4)
        }
      } header: {
        Text("From Chat")
      } footer: {
        Text("Nothing changes a Find until you accept it.")
      }
    }
  }
}

/// Paste takes the same text `stage_find_results` does.
struct FindChatPasteButton: View {
  let model: PendingFindListModel

  var body: some View {
    Button("Paste Answers", systemImage: "doc.on.clipboard") {
      guard let text = UIPasteboard.general.string else { return }
      Task { await model.pasteChatResults(text) }
    }
  }
}
