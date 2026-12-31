import CockpitCore
import LLMClientKit
import SwiftUI
import SQLiteData

struct SettingsView: View {
  let model: ShellModel
  let followingModel: FollowingModel
  let dailyLinkModel: DailyLinkModel
  let morningPrep: MorningPrep
  let startup: CockpitStartup
  let offerAlerts: OfferAlertsModel
  @AppStorage(CockpitCloudSync.disabledOnDeviceKey) private var syncHeld = false
  @FetchOne(ComposingDevice.all) private var designation: ComposingDevice?
  @FetchOne(DeviceState.all) private var deviceState: DeviceState?
  @State private var gmailAuthorizationProbe = GmailAuthorizationProbe()
  @State private var dispositionPolicyModel = GmailDispositionPolicyModel()

  var body: some View {
    @Bindable var model = model
    NavigationStack(path: $model.settingsPath) {
      List {
        if syncHeld {
          Section("iCloud") {
            Button("Enable iCloud Sync") { Task { await startup.enableCloud() } }
          }
        }
        if startup.syncEnabled && !syncHeld {
          Section("Composing") {
            Text(designation?.deviceName ?? "No composing device")
            if designation?.deviceID != deviceState?.deviceID {
              Button("Compose on This \(startup.deviceName)") {
                Task { await startup.designate() }
              }
            }
          }
        }
        Section("You") {
          NavigationLink(value: SettingsRoute.personalKnowledge(claimID: nil)) {
            Label("You", systemImage: "person.text.rectangle")
          }
        }

        Section("Following") {
          NavigationLink(value: SettingsRoute.following) {
            Label("Following", systemImage: "dot.radiowaves.left.and.right")
          }
          NavigationLink(value: SettingsRoute.interestAreas) {
            Label("Interest Areas", systemImage: "square.grid.2x2")
          }
          NavigationLink(value: SettingsRoute.subfeedRouting) {
            Label("Sub-feed routing", systemImage: "arrow.triangle.branch")
          }
        }

        Section {
          NavigationLink(value: SettingsRoute.offerAlerts) {
            Label("Offer alerts", systemImage: "bell.badge")
          }
        }

        Section {
          NavigationLink(value: SettingsRoute.dailyLinks) { Label("Daily links", systemImage: "link") }
          NewYorkListSettingsLink()
          NavigationLink(value: SettingsRoute.morningPrep) {
            Label("Morning prep", systemImage: "sunrise")
          }
        }

        ChatShareSettingsSection()

        Section("Intelligence") {
          NavigationLink(value: SettingsRoute.ai) {
            Label("AI Settings", systemImage: "brain")
          }
        }

        Section {
          ForEach(dispositionPolicyModel.allKinds, id: \.rawValue) { kind in
            Toggle(
              kind.displayName,
              isOn: Binding(
                get: { dispositionPolicyModel.isEnabled(kind) },
                set: { on in Task { await dispositionPolicyModel.setEnabled(kind, on) } }
              )
            )
          }
        } header: {
          Text("Automatic dispositions")
        } footer: {
          Text("When on, Cockpit disposes matching messages through the same barrier and Undo log as a manual Archive or Trash. You turn each policy on yourself — Cockpit never establishes one for you, and turning one off leaves past dispositions in place.")
        }

        Section("Developer") {
          NavigationLink(value: SettingsRoute.gmailAuthorizationProbe) {
            Label("Gmail authorization probe", systemImage: "envelope.badge")
          }
        }
      }
      .navigationTitle("Settings")
      .task { try? await dispositionPolicyModel.$policies.load() }
      .navigationDestination(for: SettingsRoute.self) { route in
        switch route {
        case .following:
          FollowingView(model: followingModel)
        case .subfeedRouting:
          SubfeedRoutingView(model: followingModel)
        case let .streamHandling(streamID):
          StreamHandlingView(streamID: streamID)
        case .interestAreas:
          InterestAreasView()
        case .personalKnowledge:
          PersonalKnowledgeView()
        case .ai:
          AISettingsView()
        case .dailyLinks:
          DailyLinksView(model: dailyLinkModel)
        case let .reader(contentPieceID):
          ReaderView(
            contentPieceID: contentPieceID,
            onSourceDisposed: { model.popSettings(ifShowing: route) }
          )
        case .gmailAuthorizationProbe:
          GmailAuthorizationProbeView(probe: gmailAuthorizationProbe, morningPrep: morningPrep)
        case .morningPrep:
          MorningPrepSettingsView(model: morningPrep)
        case .offerAlerts:
          OfferAlertsSettingsView(model: offerAlerts)
        case let .offerAlert(messageID):
          OfferAlertMessageView(messageID: messageID, model: model, offerAlerts: offerAlerts)
        }
      }
    }
  }
}

private struct InterestAreasView: View {
  var body: some View {
    ContentUnavailableView(
      "No Interest Areas Yet", systemImage: "square.grid.2x2",
      description: Text("Interest Areas are created while you set up Streams."))
      .navigationTitle("Interest Areas")
  }
}

private struct AISettingsView: View {
  @State private var model = AISettingsModel()

  var body: some View {
    @Bindable var model = model
    List {
      Section {
        Picker("Active provider", selection: $model.provider) {
          ForEach(model.providers) { provider in
            Text(provider.displayName).tag(provider)
          }
        }
        .onChange(of: model.provider) { model.persistPreferredProvider() }
        SecureField("API key", text: $model.draftKey)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .accessibilityLabel("\(model.provider.displayName) API key")
        Button("Save Key") { model.saveButtonTapped() }
          .disabled(model.draftKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        if model.maskedKeyForSelected == nil {
          Text("No key saved for \(model.provider.displayName) yet — Cockpit will use whichever other provider is configured, or the on-device model.")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      } header: {
        Text("Frontier Model")
      } footer: {
        Text("Cockpit uses the on-device model for everyday work. When a frontier model is needed — like reviewing a Jon Brain import — it uses the active provider above. Enter a key for each provider you want available. Keys are stored in your Keychain, synced across your own devices via iCloud, and never in a synced database table.")
      }

      if !model.maskedKeys.isEmpty {
        Section("Configured Keys") {
          ForEach(model.providers) { provider in
            if let masked = model.maskedKeys[provider] {
              HStack {
                VStack(alignment: .leading, spacing: 2) {
                  Text(provider.displayName)
                  Text(masked)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Remove", role: .destructive) {
                  model.clearButtonTapped(provider)
                }
              }
            }
          }
        }
      }
    }
    .navigationTitle("AI Settings")
    .onAppear { model.refresh() }
    .safeAreaInset(edge: .bottom) {
      if let status = model.statusMessage {
        HStack {
          Text(status)
          Spacer()
          Button("Dismiss") { model.statusMessage = nil }
        }
        .font(.callout)
        .padding()
        .background(.regularMaterial)
      }
    }
  }
}
