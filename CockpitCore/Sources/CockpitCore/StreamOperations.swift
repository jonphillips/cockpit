import Foundation
import SQLiteData

public struct StreamDraft: Equatable, Identifiable, Sendable {
  public var id: UUID?
  public var name: String
  public var publisher: String
  public var transport: StreamTransport
  public var locator: String
  public var interestAreaName: String
  public var handling: StreamHandling
  public var handlingGuidance: String
  public var isEssential: Bool
  public var isGrabBag: Bool

  public init(
    id: UUID? = nil,
    name: String = "",
    publisher: String = "",
    transport: StreamTransport = .rss,
    locator: String = "",
    interestAreaName: String = "General",
    handling: StreamHandling = .following,
    handlingGuidance: String = "",
    isEssential: Bool = false,
    isGrabBag: Bool = false
  ) {
    self.id = id
    self.name = name
    self.publisher = publisher
    self.transport = transport
    self.locator = locator
    self.interestAreaName = interestAreaName
    self.handling = handling
    self.handlingGuidance = handlingGuidance
    self.isEssential = isEssential
    self.isGrabBag = isGrabBag
  }
}

public enum StreamOperations {
  public enum Failure: Error, Equatable, Sendable {
    case missingStream
    case missingRequiredField
    case emptyRoutingLocator
    case listedRequiresFeedTransport
  }

  public static func activeStreams(in db: Database) throws -> [Stream] {
    try Stream.where { $0.followState.eq(StreamFollowState.active) }
      .order { $0.id }
      .fetchAll(db)
  }

  public static func save(
    _ draft: StreamDraft,
    original: StreamDraft? = nil,
    streamID: Stream.ID,
    interestAreaID: InterestArea.ID,
    in db: Database
  ) throws {
    let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
    let publisher = draft.publisher.trimmingCharacters(in: .whitespacesAndNewlines)
    let locator = draft.locator.trimmingCharacters(in: .whitespacesAndNewlines)
    let interestAreaName = draft.interestAreaName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, !publisher.isEmpty, !locator.isEmpty, !interestAreaName.isEmpty else {
      throw Failure.missingRequiredField
    }
    guard draft.handling != .listed || draft.transport != .gmail else {
      throw Failure.listedRequiresFeedTransport
    }
    let isEssential = draft.handling == .listed ? false : draft.isEssential

    if let id = draft.id {
      try update(
        id, draft: draft, original: original, name: name, publisher: publisher, locator: locator,
        interestAreaName: interestAreaName, interestAreaID: interestAreaID, isEssential: isEssential, in: db)
    } else {
      let areaID = try resolveInterestArea(interestAreaName, id: interestAreaID, in: db)
      try Stream.insert {
        Stream.Draft(
          Stream(
            id: streamID,
            name: name,
            publisher: publisher,
            interestAreaID: areaID,
            transport: draft.transport,
            locator: locator,
            handling: draft.handling,
            handlingGuidance: draft.handlingGuidance,
            isEssential: isEssential,
            isGrabBag: draft.isGrabBag
          )
        )
      }.execute(db)
    }

    // This is a deterministic relationship repair, not Gmail acquisition or a provider action.
    // It lets a manually configured Feed Me-style Stream claim already-ingested matching mail.
    if draft.transport == .gmail && (original == nil || original?.transport != draft.transport || original?.locator != draft.locator) {
      let linked = try GmailStreamResolver.linkUnresolvedArtifacts(in: db)
      if !linked.isEmpty {
        _ = try EmailTreatmentOperations.classify(emailContentPieceIDs: linked, in: db)
      }
    }
  }

  public static func setFollowState(
    _ followState: StreamFollowState,
    for streamID: Stream.ID,
    in db: Database
  ) throws {
    guard try Stream.find(streamID).fetchOne(db) != nil else { throw Failure.missingStream }
    try Stream.find(streamID).update { $0.followState = #bind(followState) }.execute(db)
  }

  /// Persists one explicit sub-feed routing edit. The locator is canonicalized before the write so
  /// a List-ID display form and its bracketed value always update the same rule.
  public static func saveRoutingRule(
    _ rule: ContentRoleRoutingRule, in db: Database
  ) throws {
    let locator = CurationRouting.canonicalLocator(rule.locator)
    guard !locator.isEmpty else { throw Failure.emptyRoutingLocator }
    try ContentRoleRoutingRule.upsert {
      ContentRoleRoutingRule.Draft(
        ContentRoleRoutingRule(
          locator: locator, role: rule.role, isFollowed: rule.isFollowed, isMuted: rule.isMuted))
    }.execute(db)
  }

  public static func insertSeedsIfMissing(in db: Database) throws {
    let interestArea = StreamSeed.interestArea
    if try InterestArea.find(interestArea.id).fetchOne(db) == nil {
      try InterestArea.insert { InterestArea.Draft(interestArea) }.execute(db)
    }
    for stream in StreamSeed.streams where try Stream.find(stream.id).fetchOne(db) == nil {
      try Stream.insert { Stream.Draft(stream) }.execute(db)
    }
  }

  private static func resolveInterestArea(
    _ name: String, id: InterestArea.ID, in db: Database
  ) throws -> InterestArea.ID {
    if let area = try matchingInterestArea(named: name, in: db) { return area.id }
    try InterestArea.insert { InterestArea.Draft(InterestArea(id: id, name: name)) }.execute(db)
    return id
  }

  private static func matchingInterestArea(named name: String, in db: Database) throws -> InterestArea? {
    try InterestArea.all.fetchAll(db)
      .filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }
      .sorted { $0.id.uuidString < $1.id.uuidString }
      .first
  }
}

extension StreamOperations {
  private static func update(
    _ id: Stream.ID, draft: StreamDraft, original: StreamDraft?, name: String, publisher: String,
    locator: String, interestAreaName: String, interestAreaID: InterestArea.ID, isEssential: Bool,
    in db: Database
  ) throws {
    guard let current = try Stream.find(id).fetchOne(db) else { throw Failure.missingStream }
    if original?.name != draft.name {
      try Stream.find(id).update { $0.name = #bind(name) }.execute(db)
    }
    if original?.publisher != draft.publisher {
      try Stream.find(id).update { $0.publisher = #bind(publisher) }.execute(db)
    }
    if original?.interestAreaName != draft.interestAreaName {
      let areaID = try resolveInterestArea(interestAreaName, id: interestAreaID, in: db)
      try Stream.find(id).update { $0.interestAreaID = #bind(areaID) }.execute(db)
    }
    if original?.transport != draft.transport {
      try Stream.find(id).update { $0.transport = #bind(draft.transport) }.execute(db)
    }
    if original?.locator != draft.locator {
      try Stream.find(id).update { $0.locator = #bind(locator) }.execute(db)
    }
    if original?.handling != draft.handling {
      try Stream.find(id).update { $0.handling = #bind(draft.handling) }.execute(db)
    }
    if original?.handlingGuidance != draft.handlingGuidance {
      try Stream.find(id).update { $0.handlingGuidance = #bind(draft.handlingGuidance) }.execute(db)
    }
    let savedHandling = original?.handling != draft.handling ? draft.handling : current.handling
    if original?.isEssential != draft.isEssential || (draft.handling == .listed && original?.handling != .listed) {
      let savedEssential = savedHandling == .listed ? false : isEssential
      try Stream.find(id).update { $0.isEssential = #bind(savedEssential) }.execute(db)
    }
    if original?.isGrabBag != draft.isGrabBag {
      try Stream.find(id).update { $0.isGrabBag = #bind(draft.isGrabBag) }.execute(db)
    }
  }
}

public enum StreamSeed {
  public static let interestArea = InterestArea(
    id: UUID(uuidString: "2A8B00F4-994B-4ED9-9703-70E81975CC31")!,
    name: "Technology & Making"
  )

  public static let streams: [Stream] = [
    Stream(
      id: UUID(uuidString: "107C6C54-D4AA-44B1-98C2-53471AD91D95")!,
      name: "Slow Boring",
      publisher: "Matthew Yglesias",
      interestAreaID: interestArea.id,
      transport: .rss,
      locator: "https://www.slowboring.com/feed",
      handlingGuidance: "Treat Slow Boring as a writer I generally want available rather than a publication to filter aggressively. Brief the thesis enough that I can decide whether to read now, later, or skip. Elevate an issue when it strongly intersects with an existing Interest, but do not infer that skipping an issue means I no longer care about the writer/topic."
    ),
    Stream(
      id: UUID(uuidString: "6FF0BB87-74D5-4204-BB22-3248DDDF6FD1")!,
      name: "Astral Codex Ten",
      publisher: "Scott Alexander",
      interestAreaID: interestArea.id,
      transport: .rss,
      locator: "https://www.astralcodexten.com/feed",
      handlingGuidance: "Brief substantive essays enough to decide whether to read and screen community/announcement-style posts much more aggressively. Do not treat every post from the same publication as equally valuable merely because the sender is high-signal."
    ),
    Stream(
      id: UUID(uuidString: "B7A28B6E-BD34-4D12-9E6D-A8E63A99A3A4")!,
      name: "Techmeme",
      publisher: "Techmeme",
      interestAreaID: interestArea.id,
      transport: .rss,
      locator: "https://www.techmeme.com/feed.xml",
      handlingGuidance: "Screen the technology stories for developments that materially intersect with my current interests—especially AI capabilities, developer tooling, Apple/mobile platforms, and changes that could affect the app family. Routine industry deal/news churn can stay suppressed. When a platform release could expand an actual harness, surface it with the concrete reason it matters."
    ),
    Stream(
      id: UUID(uuidString: "65D970B1-AC82-40FE-9F3B-A9C71E6BEAD5")!,
      name: "Point-Free",
      publisher: "Point-Free",
      interestAreaID: interestArea.id,
      transport: .rss,
      locator: "https://www.pointfree.co/feed/episodes.xml",
      handlingGuidance: "Treat Point-Free as an architecture/tooling source relevant to patterns actually used in the app family. Surface library changes, techniques, or releases that could materially improve our current architecture. Do not surface every product update merely because we use Point-Free libraries. Explain the concrete seam or problem a new capability might affect."
    ),
    Stream(
      id: UUID(uuidString: "D489292C-C1BA-4F9F-824F-A749C4847D8F")!,
      name: "Benedict Evans",
      publisher: "Benedict Evans",
      interestAreaID: interestArea.id,
      transport: .rss,
      locator: "https://www.ben-evans.com/benedictevans?format=RSS",
      handlingGuidance: "Screen the newsletter for AI/platform/technology analysis that is unusually relevant to my current thinking. Preserve the high-level argument when it is useful, but avoid surfacing every industry link. If a contained item changes the practical capability landscape for my apps, elevate it separately."
    ),
  ]
}
