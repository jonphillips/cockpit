import CockpitCore
import Dependencies
import GoogleSignIn
import GoogleSignInSwift
import Observation
import SQLiteData
import SwiftUI
import UIKit
import UserNotifications

@main
struct CockpitApp: App {
  @UIApplicationDelegateAdaptor(CockpitAppDelegate.self) private var appDelegate
  @State private var startup: CockpitStartup
  init() {
    prepareDependencies {
      try! $0.bootstrapDatabase()
      $0.backgroundTime = BackgroundTimeWiring.client
      $0.gmailDispositionClient = GmailDispositionWiring.liveClient
      $0.gmailReadStateClient = GmailDispositionWiring.liveReadStateClient
      $0.gmailReplyClient = GmailReplyWiring.liveClient
      $0.findReferralHandoffClient = FindReferralHandoffWiring.liveClient
    }
    _startup = State(initialValue: CockpitStartup())
    Task.detached(priority: .utility) { TrackerDomainList.warm() }
    _ = MorningPrepWiring.shared
  }

  var body: some Scene {
    WindowGroup {
      Group {
        if startup.ready {
          CockpitRootView(offerAlerts: appDelegate.offerAlertsModel, startup: startup)
        } else if let error = startup.error {
          ContentUnavailableView {
            Label("Couldn’t get your things from iCloud", systemImage: "icloud.slash")
          } description: {
            Text(error)
          } actions: {
            Button("Try Again") { Task { await startup.start() } }
            Button("Use Without iCloud") { startup.useWithoutCloud() }
          }
        } else {
          ProgressView("Getting your things from iCloud")
            .task { await startup.start() }
        }
      }
        .onOpenURL { url in
          _ = GIDSignIn.sharedInstance.handle(url)
        }
    }
    .backgroundTask(.appRefresh(MorningPrepWiring.backgroundTaskIdentifier)) {
      await MorningPrepWiring.handleBackgroundRefresh()
    }
  }
}

@MainActor
final class CockpitAppDelegate: NSObject, UIApplicationDelegate, @preconcurrency UNUserNotificationCenterDelegate {
  let offerAlertsModel = OfferAlertsModel(
    environment: Bundle.main.object(forInfoDictionaryKey: "OfferWatchAPNSEnvironment") as? String ?? "sandbox")

  func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    let token = deviceToken.map { String(format: "%02x", $0) }.joined()
    offerAlertsModel.didRegister(deviceToken: token)
  }

  func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
    offerAlertsModel.didFailRegistration(error.localizedDescription)
  }

  func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    return true
  }

  func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
    if response.notification.request.content.userInfo["kind"] as? String == "mail",
      let messageID = response.notification.request.content.userInfo["source"] as? String {
      offerAlertsModel.notificationTapped(messageID: messageID)
    }
    completionHandler()
  }

  func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
    completionHandler([.banner, .list, .sound])
  }
}

@MainActor
private struct CockpitRootView: View {
  let offerAlerts: OfferAlertsModel
  let startup: CockpitStartup
  @State private var shellModel = ShellModel()
  @State private var followingModel = FollowingModel()
  @State private var editionModel = EditionModel()
  @State private var listedFeedsModel: ListedFeedsModel
  @State private var todayModel: TodayModel
  @State private var dispositionQueue: GmailDispositionQueue
  @State private var readingQueueModel: TodayReadingQueueModel
  @State private var dailyLinkModel = DailyLinkModel()
  @State private var pendingFindModel = PendingFindListModel()
  @State private var morningPrep: MorningPrep
  @State private var feedSelection: FeedsSelection? = .all
  @Environment(\.scenePhase) private var scenePhase

  init(offerAlerts: OfferAlertsModel, startup: CockpitStartup) {
    self.startup = startup; self.offerAlerts = offerAlerts
    let morningPrep = MorningPrepWiring.shared
    let listedFeedsModel = ListedFeedsModel()
    let dispositionQueue = GmailDispositionQueue.shared
    _listedFeedsModel = State(initialValue: listedFeedsModel)
    _dispositionQueue = State(initialValue: dispositionQueue)
    _todayModel = State(initialValue: TodayModel(
      listedFeedsModel: listedFeedsModel, dispositionQueue: dispositionQueue))
    _readingQueueModel = State(initialValue: TodayReadingQueueModel(dispositionQueue: dispositionQueue))
    _morningPrep = State(initialValue: morningPrep); _followingModel = State(initialValue: FollowingModel(morningPrep: morningPrep))
  }

  var body: some View {
    @Bindable var shellModel = shellModel
    TabView(selection: $shellModel.selection) {
      Tab("Today", systemImage: "sun.max", value: .today) {
        TodayView(
          model: todayModel,
          queueModel: readingQueueModel,
          tailModel: editionModel,
          morningPrep: morningPrep,
          dailyLinkModel: dailyLinkModel,
          shellModel: shellModel,
          feedSelection: $feedSelection,
          didChangeQueue: reloadTodayAndQueue
        )
      }
      Tab("Process", systemImage: "list.bullet.rectangle", value: .process) {
        ProcessView(
          model: readingQueueModel,
          tailModel: editionModel,
          isActive: shellModel.selection == .process,
          didChangeQueue: reloadTodayAndQueue
        )
      }
      Tab("Feeds", systemImage: "dot.radiowaves.up.forward", value: .feeds) {
        FeedsView(
          model: listedFeedsModel, followingModel: followingModel,
          selection: $feedSelection)
      }
      FindsTab(model: pendingFindModel)
      Tab("Later", systemImage: "clock", value: .later) {
        ContentPieceListView(destination: .later)
      }
      Tab("Library", systemImage: "books.vertical", value: .library) {
        ContentPieceListView(destination: .library)
      }
      Tab("Settings", systemImage: "gearshape", value: .settings) {
        SettingsView(
          model: shellModel, followingModel: followingModel,
          dailyLinkModel: dailyLinkModel, morningPrep: morningPrep, startup: startup, offerAlerts: offerAlerts)
      }
    }
    .tabViewStyle(.sidebarAdaptable)
    .tint(Theme.accent)
    .task {
      shellModel.connectProcessSelection { contentPieceID in
        if let contentPieceID {
          readingQueueModel.open(contentPieceID)
        }
      }
      await readingQueueModel.reload()
      await pendingFindModel.refreshHandoffState()
    }
    .task {
      await handleForegroundArrival()
      await reloadTodayAndQueue()
      try? await listedFeedsModel.reload()
    }
    .onChange(of: shellModel.selection) { oldSelection, newSelection in
      guard oldSelection == .process, newSelection != .process else { return }
      Task {
        await readingQueueModel.leaveProcess()
        await reloadTodayAndQueue()
      }
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .background {
        Task {
          await morningPrep.foregroundDidChange(isActive: false)
          await morningPrep.scheduleNextRefresh()
        }
      }
      guard phase == .active else { return }
      Task {
        await handleForegroundArrival()
        await pendingFindModel.refreshHandoffState()
        await readingQueueModel.reload()
        try? await todayModel.$content.load()
        try? await todayModel.$offers.load()
        try? await listedFeedsModel.reload()
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
      Task { try? await listedFeedsModel.reload() }
    }
    .offerWatchRouting(model: offerAlerts, shellModel: shellModel)
  }

  @MainActor
  private func reloadTodayAndQueue() async {
    try? await todayModel.$content.load()
    try? await todayModel.$offers.load()
    await readingQueueModel.reload()
  }

}

@MainActor
private extension CockpitRootView {
  func handleForegroundArrival() async {
    guard scenePhase == .active else {
      await morningPrep.foregroundDidChange(isActive: false)
      return
    }
    morningPrep.recordOpen()
    await morningPrep.foregroundDidChange(isActive: true)
  }
}

@MainActor
private struct FindsTab: TabContent {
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
private extension View {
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
