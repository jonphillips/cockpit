import CockpitCore
import CoreLocation
import MapKit
import MapPlacesKit
import SwiftUI

/// Pick the Apple Maps place for a Find, then hand it to the system share sheet, where Bright Lights
/// or Galavant confirm and keep it.
struct SendPlaceSheet: View {
  @Bindable var model: SendPlaceModel
  let finish: () async -> Void
  @State private var shareItem: PlaceShareItem?
  @State private var isResolving = false
  @State private var resolveFailed = false

  var body: some View {
    NavigationStack {
      List {
        Section {
          if let passage = model.passage { Text(passage).font(.callout.italic()) }
        } footer: {
          Text(SendPlaceModel.crossoverNote)
        }
        Section("Apple Maps") {
          switch model.phase {
          case let .failed(message):
            Text(message).foregroundStyle(.red)
            Button("Try Again", systemImage: "arrow.clockwise") { Task { await model.search() } }
          case .searching where model.results.isEmpty:
            ProgressView()
          case .searched where model.results.isEmpty:
            Text("No places found.").foregroundStyle(.secondary)
          default:
            ForEach(model.results) { place in
              Button { choose(place) } label: {
                VStack(alignment: .leading, spacing: 2) {
                  Text(place.name).foregroundStyle(.primary)
                  if !place.subtitle.isEmpty {
                    Text(place.subtitle).font(.caption).foregroundStyle(.secondary)
                  }
                }
              }
              .disabled(isResolving)
            }
          }
        }
      }
      .searchable(text: $model.query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search Maps")
      .onSubmit(of: .search) { Task { await model.search() } }
      .navigationTitle("Send Place")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { Task { await finish() } }
        }
      }
      .task { await model.search() }
      .alert("Couldn't Open That Place", isPresented: $resolveFailed) {
        Button("OK", role: .cancel) {}
      } message: {
        Text("Apple Maps couldn't load it. Pick it again.")
      }
      .alert("Couldn't Save Find", isPresented: Binding(
        get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
      ) {
        Button("OK", role: .cancel) {}
      } message: {
        Text(model.errorMessage ?? "")
      }
      .sheet(item: $shareItem) { item in
        PlaceActivityView(mapItem: item.mapItem) { completed in
          shareItem = nil
          Task {
            let done = await model.shareFinished(completed: completed)
            if done { await finish() }
          }
        }
        .presentationDetents([.medium, .large])
      }
    }
  }

  private func choose(_ place: MapPlace) {
    model.choose(place)
    isResolving = true
    Task {
      defer { isResolving = false }
      if let item = await PlaceShareItem.make(for: place) {
        shareItem = item
      } else {
        model.clearChoice()
        resolveFailed = true
      }
    }
  }
}

struct PlaceShareItem: Identifiable {
  let id = UUID()
  let mapItem: MKMapItem

  /// The Apple Maps item from its identifier, else one built from what the search found.
  @MainActor
  static func make(for place: MapPlace) async -> PlaceShareItem? {
    if let raw = place.mapItemIdentifier {
      // A result with an identity shares that identity or fails; it is never downgraded.
      guard let identifier = MKMapItem.Identifier(rawValue: raw),
        let item = try? await MKMapItemRequest(mapItemIdentifier: identifier).mapItem
      else { return nil }
      return PlaceShareItem(mapItem: item)
    }
    let address = place.address.flatMap { MKAddress(fullAddress: $0, shortAddress: nil) }
    let item = MKMapItem(location: CLLocation(latitude: place.latitude, longitude: place.longitude), address: address)
    item.name = place.name
    item.phoneNumber = place.phone
    item.url = place.url.flatMap(URL.init(string:))
    return PlaceShareItem(mapItem: item)
  }
}

/// The system share sheet, reporting whether the person finished sharing.
struct PlaceActivityView: UIViewControllerRepresentable {
  let mapItem: MKMapItem
  let completion: (Bool) -> Void

  func makeUIViewController(context: Context) -> UIActivityViewController {
    // The configuration is the route for an item that writes its own types, which is what the other apps read.
    let configuration = UIActivityItemsConfiguration(objects: [mapItem])
    let name = mapItem.name
    configuration.metadataProvider = { $0 == .title ? name : nil }
    let controller = UIActivityViewController(activityItemsConfiguration: configuration)
    controller.completionWithItemsHandler = { _, completed, _, _ in completion(completed) }
    return controller
  }

  func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
