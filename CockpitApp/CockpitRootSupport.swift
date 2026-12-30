import CockpitCore
import SwiftUI

@MainActor
struct FindsTab: TabContent {
  typealias TabValue = ShellModel.Destination

  let model: PendingFindListModel

  var body: some TabContent<TabValue> {
    Tab("Finds", systemImage: "sparkle.magnifyingglass", value: .finds) {
      FindsView(model: model)
    }
    .badge(model.needsDecisionCount)
  }
}

@MainActor
extension View {
  func offerWatchRouting(model: OfferAlertsModel, shellModel: ShellModel) -> some View {
    onChange(of: model.pendingMessageID) { _, messageID in
      guard let messageID else { return }
      shellModel.pushSettings(.offerAlert(messageID: messageID))
      model.clearPendingTap()
    }
    .task {
      if let messageID = model.pendingMessageID,
        !shellModel.settingsPath.contains(.offerAlert(messageID: messageID)) {
        shellModel.pushSettings(.offerAlert(messageID: messageID))
        model.clearPendingTap()
      }
    }
  }
}
