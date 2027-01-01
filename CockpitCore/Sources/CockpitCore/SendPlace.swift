import Dependencies
import Foundation
import MapPlacesKit
import Observation
import SQLiteData

/// Where Send Place appears for a Find (DECISIONS §49). An extracted Find's kind can be wrong,
/// so every kind except recipe can reach it; a place kind just puts it first.
public enum SendPlaceOffer: Equatable, Sendable {
  case leading
  case inMenu
  case none

  /// Kinds that are plainly somewhere to go. Explicit, not a classifier.
  static let placeKinds: Set<String> = [
    "place", "restaurant", "bar", "cafe", "bakery", "hotel", "shop", "store", "museum", "gallery",
  ]

  public static func offer(kind: String, state: PendingFindState) -> SendPlaceOffer {
    guard state == .pending || state == .confirmed, !RecipeCandidateKind.matches(kind) else { return .none }
    let normalized = kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return placeKinds.contains(normalized) ? .leading : .inMenu
  }

  public var isOffered: Bool { self != .none }
}

/// Picking the Apple Maps place for a Find and handing it to the system share sheet. Bright Lights
/// and Galavant confirm and own what they save; Cockpit stores no address, coordinate or Maps
/// identifier and never claims the other app added anything.
@MainActor
@Observable
public final class SendPlaceModel: Identifiable {
  public struct Subject: Equatable, Sendable {
    public var findID: PendingFind.ID
    public var name: String
    public var passage: String?

    public init(findID: PendingFind.ID, name: String, passage: String?) {
      self.findID = findID
      self.name = name
      self.passage = passage
    }
  }

  public enum Phase: Equatable, Sendable {
    case idle
    case searching
    case searched
    case failed(String)
  }

  @ObservationIgnored @Dependency(\.mapPlaceSearch) private var client
  @ObservationIgnored @Dependency(\.defaultDatabase) private var database

  public let subject: Subject
  public var query: String
  public private(set) var results: [MapPlace] = []
  public private(set) var phase: Phase = .idle
  private var searchGeneration = 0
  /// Set only by `choose`. Never filled in for Jon, even with a single result.
  public private(set) var chosen: MapPlace?
  public var errorMessage: String?

  public nonisolated let id: PendingFind.ID

  /// What the sheet says about what crosses over.
  public static let crossoverNote = "Only the place is sent. The passage and link stay on this Find."

  public init(subject: Subject) {
    self.subject = subject
    id = subject.findID
    query = subject.name
  }

  public var passage: String? {
    guard let passage = subject.passage?.trimmingCharacters(in: .whitespacesAndNewlines), !passage.isEmpty
    else { return nil }
    return passage
  }

  /// Searches Apple Maps worldwide for the current query. Retry by calling it again.
  public func search() async {
    let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else {
      results = []
      phase = .idle
      return
    }
    phase = .searching
    searchGeneration += 1
    let generation = searchGeneration
    do {
      let found = try await client.search(text, .worldwide)
      guard !Task.isCancelled, generation == searchGeneration else { return }
      results = found
      phase = .searched
    } catch is CancellationError {
    } catch {
      guard generation == searchGeneration else { return }
      results = []
      phase = .failed(error.localizedDescription)
    }
  }

  public func choose(_ place: MapPlace) { chosen = place }

  public func clearChoice() { chosen = nil }

  /// The share sheet closed. Completing it confirms a pending Find; cancelling writes nothing.
  /// A Find that is already confirmed, or further along, is left as it is.
  @discardableResult
  public func shareFinished(completed: Bool) async -> Bool {
    chosen = nil
    guard completed else { return false }
    let id = subject.findID
    do {
      try await database.write { db in
        guard try PendingFind.find(id).fetchOne(db)?.state == .pending else { return }
        try PendingFindOperations.confirm(id, in: db)
      }
      return true
    } catch {
      errorMessage = "The place was shared, but Cockpit couldn't save this Find. \(error.localizedDescription)"
      return false
    }
  }
}
