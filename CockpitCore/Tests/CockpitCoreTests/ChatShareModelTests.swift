import ChatAccessKit
@testable import CockpitCore
import Dependencies
import DependenciesTestSupport
import Foundation
import SQLiteData
import Testing

@Suite(
  .serialized,
  .dependencies {
    $0.uuid = .incrementing
    $0.date.now = Date(timeIntervalSince1970: 1_000_000)
    $0.continuousClock = ImmediateClock()
    try $0.bootstrapDatabase()
  }
)
@MainActor
struct ChatShareModelTests {
  @Dependency(\.defaultDatabase) private var database

  @Test func sharingIsOffByDefaultAndWritesNothing() async throws {
    try await Fixture.run { fixture in
      let model = fixture.model()
      #expect(!model.isEnabled)
      try await addNote("Mine")

      await model.foreground()
      await model.background()
      await model.refresh()

      #expect(fixture.resolutions == 0)
      #expect(fixture.files().isEmpty)
    }
  }

  @Test func turningItOnWritesThisDevicesExportAndTurningItOffRemovesIt() async throws {
    try await Fixture.run { fixture in
      try await addNote("Mine")
      let model = fixture.model()

      await model.setEnabled(true)

      #expect(model.errorMessage == nil)
      #expect(model.lastExportDate == Date(timeIntervalSince1970: 1_000_000))
      let export = try fixture.export()
      #expect(export.notes.map(\.words) == ["Mine"])
      #expect(export.device == "iPad")

      // Another device's export is not this one's to remove.
      let other = fixture.folder.exportsURL.appending(path: "other.json")
      try Data("{}".utf8).write(to: other)
      await model.setEnabled(false)

      #expect(fixture.files() == ["other.json"])
      #expect(model.errorMessage == nil)
      await model.foreground()
      await model.background()
      #expect(fixture.files() == ["other.json"])
    }
  }

  @Test func theChoiceIsRemembered() async throws {
    try await Fixture.run { fixture in
      await fixture.model().setEnabled(true)
      #expect(fixture.model().isEnabled)
    }
  }

  @Test func aChangeIsWrittenWhileItIsOn() async throws {
    try await Fixture.run { fixture in
      let model = fixture.model()
      await model.setEnabled(true)
      #expect(try fixture.export().notes.isEmpty)

      try await addNote("Added later")

      // Returns as soon as it lands; the bound is only for a very slow test host.
      for _ in 0..<3_000 {
        if try fixture.export().notes.count == 1 { break }
        try await Task.sleep(for: .milliseconds(10))
      }
      #expect(try fixture.export().notes.map(\.words) == ["Added later"])
      await model.setEnabled(false)
    }
  }

  @Test func backgroundingWritesAChangeInsideTheThrottle() async throws {
    try await Fixture.run { fixture in
      try await withDependencies {
        // A clock that never fires holds the change observer back.
        $0.continuousClock = TestClock()
      } operation: {
        let model = fixture.model()
        await model.setEnabled(true)
        try await addNote("Not yet written")

        await model.background()

        #expect(try fixture.export().notes.map(\.words) == ["Not yet written"])
        await model.setEnabled(false)
      }
    }
  }

  @Test func aFailedRemovalIsTriedAgain() async throws {
    try await Fixture.run { fixture in
      let model = fixture.model()
      await model.setEnabled(true)
      fixture.isUnavailable = true

      await model.setEnabled(false)
      #expect(model.errorMessage != nil)
      #expect(fixture.files().count == 1)

      fixture.isUnavailable = false
      await model.foreground()
      #expect(fixture.files().isEmpty)
      #expect(model.errorMessage == nil)
    }
  }

  @Test func turningItBackOnWaitsForTheRemovalToFinish() async throws {
    try await Fixture.run { fixture in
      try await withDependencies {
        // The change observer is held still, so only the switch looks for the folder.
        $0.continuousClock = TestClock()
      } operation: {
        let model = fixture.model()
        await model.setEnabled(true)
        let (gate, open) = AsyncStream<Void>.makeStream()
        fixture.gate = gate

        let off = Task { await model.setEnabled(false) }
        while fixture.resolutions < 2 { await Task.yield() }
        await model.setEnabled(true)
        // The write waits its turn rather than racing the removal.
        #expect(fixture.resolutions == 2)

        fixture.gate = nil
        open.finish()
        await off.value

        #expect(model.isEnabled)
        #expect(fixture.files().count == 1)
        #expect(model.errorMessage == nil)
        await model.setEnabled(false)
      }
    }
  }

  private func addNote(_ words: String) async throws {
    @Dependency(\.uuid) var uuid
    let id = uuid()
    try await database.write { db in
      try NoteOperations.add(NoteText(passage: nil, words: words)!, id: id, at: .distantPast, in: db)
    }
  }
}

/// A temporary folder standing in for the iCloud container, and throwaway defaults.
@MainActor
private final class Fixture {
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  let defaults = UserDefaults(suiteName: UUID().uuidString)!
  private let state = LockIsolated((resolutions: 0, isUnavailable: false))
  private let held = LockIsolated<AsyncStream<Void>?>(nil)

  /// While set, finding the folder waits for this stream to end.
  var gate: AsyncStream<Void>? {
    get { held.value }
    set { held.setValue(newValue) }
  }

  var folder: ChatAccessFolder { ChatAccessFolder(containerURL: root, isDevelopment: false) }
  var resolutions: Int { state.value.resolutions }
  var isUnavailable: Bool {
    get { state.value.isUnavailable }
    set { state.withValue { $0.isUnavailable = newValue } }
  }

  static func run(_ operation: @MainActor (Fixture) async throws -> Void) async throws {
    let fixture = Fixture()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let folder = fixture.folder
    let state = fixture.state
    let held = fixture.held
    let resolve: @Sendable () async throws -> ChatAccessFolder = {
      try state.withValue {
        $0.resolutions += 1
        if $0.isUnavailable { throw CocoaError(.fileNoSuchFile) }
      }
      if let gate = held.value { for await _ in gate {} }
      return folder
    }
    try await withDependencies {
      $0.chatAccessContainer = ChatAccessContainerClient(resolveFolder: resolve, resolveAndCreateInbox: resolve)
    } operation: {
      try await operation(fixture)
    }
  }

  func model() -> ChatShareModel {
    ChatShareModel(
      defaults: defaults, backgroundTaskClient: .testValue, deviceClient: .init(name: { "iPad" }))
  }

  func files() -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: folder.exportsURL.path)) ?? []).sorted()
  }

  func export() throws -> CockpitChatExport {
    let name = try #require(files().first { $0 != "other.json" })
    return try CockpitChatExport.decode(Data(contentsOf: folder.exportsURL.appending(path: name)))
  }
}
