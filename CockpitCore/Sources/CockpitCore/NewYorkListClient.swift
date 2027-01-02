import Dependencies
import EventKit
import Foundation
import SQLiteData

public struct NewYorkList: Equatable, Identifiable, Sendable {
  public let id: String
  public let title: String
  public init(id: String, title: String) { self.id = id; self.title = title }
}

public struct NewYorkReminder: Equatable, Sendable {
  public let title: String
  public let notes: String
  public init(find: PendingFind, sourceTitle: String, sourceURL: String? = nil) {
    title = find.name
    // A shop Jon accepted from a chat goes first: it's where the errand is.
    let shop = FindChatOperations.shop(in: find.hints).map { shop in
      [[shop.shop, shop.address].compactMap { $0 }.joined(separator: ", "), shop.price, shop.url]
        .compactMap { $0 }.joined(separator: "\n")
    }
    notes = [shop, find.descriptor, sourceTitle, find.sourceURL ?? sourceURL].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
  }
}

public enum NewYorkListFailure: LocalizedError {
  case noList, accessDenied, missingList, unavailableFind
  public var errorDescription: String? {
    switch self {
    case .noList: "Choose a New York list in Settings first."
    case .accessDenied: "Reminders access was denied. Check access in Settings."
    case .missingList: "The New York list is no longer available. Choose it again in Settings."
    case .unavailableFind: "This Find is no longer available to send."
    }
  }
}

public struct NewYorkListClient: Sendable {
  public var hasAccess: @Sendable () -> Bool
  public var requestAccess: @Sendable () async throws -> Bool
  public var lists: @Sendable () -> [NewYorkList]
  public var add: @Sendable (NewYorkReminder, String) async throws -> Void
  public var selected: @Sendable () -> String?
  public var select: @Sendable (String?) -> Void

  public init(hasAccess: @escaping @Sendable () -> Bool = { true }, requestAccess: @escaping @Sendable () async throws -> Bool,
    lists: @escaping @Sendable () -> [NewYorkList],
    add: @escaping @Sendable (NewYorkReminder, String) async throws -> Void,
    selected: @escaping @Sendable () -> String?, select: @escaping @Sendable (String?) -> Void) {
    self.hasAccess = hasAccess
    self.requestAccess = requestAccess
    self.lists = lists
    self.add = add
    self.selected = selected
    self.select = select
  }
}

private final class ReminderStore: @unchecked Sendable {
  let store = EKEventStore()
}

extension NewYorkListClient: DependencyKey {
  public static var liveValue: Self {
    let box = ReminderStore()
    let key = "CockpitNewYorkRemindersList"
    return Self(
      hasAccess: { EKEventStore.authorizationStatus(for: .reminder) == .fullAccess },
      requestAccess: { try await box.store.requestFullAccessToReminders() },
      lists: {
        box.store.calendars(for: .reminder).map { NewYorkList(id: $0.calendarIdentifier, title: $0.title) }
          .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
      },
      add: { value, listID in
        guard let calendar = box.store.calendar(withIdentifier: listID) else { throw NewYorkListFailure.missingList }
        let reminder = EKReminder(eventStore: box.store)
        reminder.title = value.title
        reminder.notes = value.notes
        reminder.calendar = calendar
        try box.store.save(reminder, commit: true)
      },
      selected: { UserDefaults.standard.string(forKey: key) },
      select: { UserDefaults.standard.set($0, forKey: key) })
  }

  public static let testValue = Self(
    requestAccess: { false }, lists: { [] }, add: { _, _ in throw NewYorkListFailure.accessDenied },
    selected: { nil }, select: { _ in })
}

extension DependencyValues {
  public var newYorkListClient: NewYorkListClient {
    get { self[NewYorkListClient.self] }
    set { self[NewYorkListClient.self] = newValue }
  }
}

/// Serializes sends on this device, including concurrent taps from different screens.
public actor NewYorkListSender {
  private var sending: Set<UUID> = []
  public init() {}

  public func send(_ id: UUID, client: NewYorkListClient, database: any DatabaseWriter) async throws {
    guard sending.insert(id).inserted else { return }
    defer { sending.remove(id) }
    guard let listID = client.selected() else { throw NewYorkListFailure.noList }
    let reminder = try await database.read { db in
      guard let find = try PendingFind.find(id).fetchOne(db) else { throw NewYorkListFailure.unavailableFind }
      if find.state == .onErrandList { return nil as NewYorkReminder? }
      guard find.state == .confirmed || find.state == .pending,
        let piece = try ContentPiece.find(find.contentPieceID).fetchOne(db)
      else { throw NewYorkListFailure.unavailableFind }
      return NewYorkReminder(find: find, sourceTitle: piece.title, sourceURL: piece.canonicalURL)
    }
    guard let reminder else { return }
    guard client.hasAccess() else { throw NewYorkListFailure.accessDenied }
    try await client.add(reminder, listID)
    try await database.write { db in
      try PendingFind.find(id).update { $0.state = #bind(PendingFindState.onErrandList) }.execute(db)
    }
  }
}

extension NewYorkListSender: DependencyKey {
  public static let liveValue = NewYorkListSender()
  public static let testValue = NewYorkListSender()
}

extension DependencyValues {
  public var newYorkListSender: NewYorkListSender {
    get { self[NewYorkListSender.self] }
    set { self[NewYorkListSender.self] = newValue }
  }
}

import Observation

@MainActor
@Observable
public final class NewYorkListSettingsModel {
  @ObservationIgnored @Dependency(\.newYorkListClient) private var client
  public private(set) var lists: [NewYorkList] = []
  public private(set) var selected: String?
  public var errorMessage: String?

  public init() { selected = client.selected() }

  /// Shows the current choice without asking for access.
  public func appeared() {
    if client.hasAccess() { lists = client.lists() }
  }

  public func loadLists() async {
    do {
      guard try await client.requestAccess() else { throw NewYorkListFailure.accessDenied }
      lists = client.lists()
      errorMessage = nil
    } catch { errorMessage = error.localizedDescription }
  }

  public func select(_ id: String?) {
    client.select(id)
    selected = id
  }
}
