import CockpitCore
import SwiftUI

struct MessageInfoView: View {
  let info: MessageInfo
  let blockingReport: EmailHTMLBlockingReport
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List {
        Section("Why it's here") {
          Text(info.whySentence)
        }
        Section("The message") {
          infoRow("Sender name", value: info.senderName)
          infoRow("Sender address", value: info.senderAddress)
          infoRow("List-ID", value: info.listID)
          infoRow("Gmail category", value: info.gmailCategory.rawValue.capitalized)
          infoRow("List-Unsubscribe", value: info.hasListUnsubscribe ? "Present" : "None")
          infoRow("Arrived", value: info.arrivedAt.formatted(date: .abbreviated, time: .shortened))
        }
        Section("What the reader blocked") {
          if blockingReport.hasRemovals {
            infoRow("Scripts", value: String(blockingReport.scriptsRemoved))
            infoRow("Tracking pixels", value: String(blockingReport.trackingPixelsRemoved))
            infoRow("Tracker-domain loads", value: String(blockingReport.trackerDomainLoadsRemoved))
            infoRow("Tracker domains", value: blockingReport.trackerDomains.isEmpty
              ? nil : blockingReport.trackerDomains.joined(separator: ", "))
            Text("Blocking happens before display and is only as complete as the list.")
              .font(.footnote)
              .foregroundStyle(.secondary)
          } else {
            Text("Nothing blocked in this message.")
          }
        }
      }
      .navigationTitle("Message Info")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }
        }
      }
    }
  }

  private func infoRow(_ label: String, value: String?) -> some View {
    let displayValue = value.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .flatMap { $0.isEmpty ? nil : $0 } ?? "None"
    return LabeledContent(label, value: displayValue)
  }
}
