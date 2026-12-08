@testable import CockpitCore
import Dependencies
import DependenciesTestSupport
import Foundation
import SQLiteData
import Testing

@Suite(.serialized, .dependencies {
  try $0.bootstrapDatabase()
})
struct CurationRoutingTests {
  @Dependency(\.defaultDatabase) private var database

  @Test("Gmail transport carries separate followed-Stream and loose-Primary roles")
  func separatesGmailRolesFromTransport() async throws {
    let activeStreamID = UUID(9_101)
    let pausedStreamID = UUID(9_102)
    let activePieceID = UUID(9_111)
    let pausedPieceID = UUID(9_112)
    let loosePieceID = UUID(9_113)
    let rssPieceID = UUID(9_114)

    try await database.write { db in
      try Stream.insert {
        Stream.Draft(Stream(
          id: activeStreamID, name: "Morning", publisher: "Publisher", transport: .gmail,
          locator: "morning.example.com", followState: .active))
      }.execute(db)
      try Stream.insert {
        Stream.Draft(Stream(
          id: pausedStreamID, name: "Paused", publisher: "Publisher", transport: .gmail,
          locator: "paused.example.com", followState: .paused))
      }.execute(db)

      for pieceID in [activePieceID, pausedPieceID, loosePieceID, rssPieceID] {
        try ContentPiece.insert {
          ContentPiece.Draft(ContentPiece(
            id: pieceID, kind: pieceID == rssPieceID ? .article : .email,
            title: pieceID.uuidString, publisher: "Publisher",
            emailTreatment: pieceID == rssPieceID ? nil : .newsletter, createdAt: .distantPast))
        }.execute(db)
      }

      try Artifact.insert {
        Artifact.Draft(Artifact(
          id: UUID(9_121), streamID: activeStreamID, transport: .gmail,
          acquiredAt: .distantPast, contentPieceID: activePieceID))
      }.execute(db)
      try Artifact.insert {
        Artifact.Draft(Artifact(
          id: UUID(9_122), streamID: pausedStreamID, transport: .gmail,
          acquiredAt: .distantPast, contentPieceID: pausedPieceID))
      }.execute(db)
      try Artifact.insert {
        Artifact.Draft(Artifact(
          id: UUID(9_123), transport: .gmail, acquiredAt: .distantPast,
          contentPieceID: loosePieceID))
      }.execute(db)
      try Artifact.insert {
        Artifact.Draft(Artifact(
          id: UUID(9_124), transport: .rss, acquiredAt: .distantPast,
          contentPieceID: rssPieceID))
      }.execute(db)
    }

    let snapshot = try await database.read { db in try CurationRouting.snapshot(in: db) }
    #expect(snapshot.followedGmailStreamContentPieceIDs == [activePieceID])
    #expect(snapshot.todayTriageGmailContentPieceIDs == [pausedPieceID, loosePieceID])
    #expect(snapshot.editionExcludedContentPieceIDs == [activePieceID, pausedPieceID, loosePieceID])
    #expect(!snapshot.editionExcludedContentPieceIDs.contains(rssPieceID))
  }

  @Test("Gmail Stream resolution and series identity share the normalized List-ID")
  func gmailLocatorIdentityStaysUnified() async throws {
    let streamID = UUID(9_201)
    let pieceID = UUID(9_202)
    let provenance = GmailArtifactProvenance(
      accountID: "jon@example.com", messageID: "message", threadID: "thread",
      rfcMessageID: nil, listUnsubscribe: nil, listID: "Morning <morning.example.com>",
      precedence: "bulk", senderAddress: "digest@example.com", sendingDomain: "example.com",
      dkimDomain: "example.com", toRecipientCount: 3, ccRecipientCount: 0)
    let provenanceJSON = String(data: try JSONEncoder().encode(provenance), encoding: .utf8)

    try await database.write { db in
      try Stream.insert {
        Stream.Draft(Stream(
          id: streamID, name: "Morning", publisher: "Publisher", transport: .gmail,
          locator: "Morning <morning.example.com>"))
      }.execute(db)
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(
          id: pieceID, kind: .email, title: "Morning issue", publisher: "Publisher",
          emailTreatment: .newsletter, createdAt: .distantPast))
      }.execute(db)
      try Artifact.insert {
        Artifact.Draft(Artifact(
          id: UUID(9_203), transport: .gmail, providerID: "gmail:message",
          acquiredAt: .distantPast, providerProvenance: provenanceJSON, contentPieceID: pieceID))
      }.execute(db)
    }

    let values = try await database.read { db in
      (
        try GmailStreamResolver.streamID(
          for: provenance, sender: "Digest <digest@example.com>", in: db),
        try GmailSeriesKey.seriesKey(forContentPieceID: pieceID, in: db)
      )
    }
    #expect(values.0 == streamID)
    #expect(values.1 == "morning.example.com")
  }

  @Test("Locator routing fans one publisher into roles, including Food")
  func routesPublisherSubfeedsByListID() async throws {
    let morningID = UUID(9_301)
    let opinionID = UUID(9_302)
    let foodID = UUID(9_303)
    let sender = "Washington Post <news@washingtonpost.com>"
    let pieces = [
      (morningID, "Morning <list.washingtonpost.com/morning>"),
      (opinionID, "Opinion <list.washingtonpost.com/opinions>"),
      (foodID, "Food <list.washingtonpost.com/food>"),
    ]

    try await database.write { db in
      for (pieceID, listID) in pieces {
        let provenance = GmailArtifactProvenance(
          accountID: "jon@example.com", messageID: pieceID.uuidString, threadID: "thread",
          rfcMessageID: nil, listUnsubscribe: nil, listID: listID, precedence: "bulk",
          senderAddress: sender, sendingDomain: "washingtonpost.com", dkimDomain: nil,
          toRecipientCount: 1, ccRecipientCount: 0)
        let provenanceJSON = String(
          data: try JSONEncoder().encode(provenance), encoding: .utf8)
        try ContentPiece.insert {
          ContentPiece.Draft(ContentPiece(
            id: pieceID, kind: .email, title: listID, publisher: "Washington Post",
            emailTreatment: .newsletter, createdAt: .distantPast))
        }.execute(db)
        try Artifact.insert {
          Artifact.Draft(Artifact(
            id: UUID(), transport: .gmail, acquiredAt: .distantPast,
            providerProvenance: provenanceJSON,
            contentPieceID: pieceID))
        }.execute(db)
      }
    }

    let snapshot = try await database.read { db in try CurationRouting.snapshot(in: db) }
    #expect(snapshot.role(for: morningID) == .dailyNews)
    #expect(snapshot.role(for: opinionID) == .opinion)
    #expect(snapshot.role(for: foodID) == .food)
    #expect(!snapshot.mutedContentPieceIDs.contains(foodID))
  }

  @Test("Author and transport do not change a locator's configured role")
  func roleIsLocatorBasedAcrossTransport() async throws {
    let rssID = UUID(9_401)
    let gmailID = UUID(9_402)
    let streamID = UUID(9_403)
    let locator = "substack.com/slowboring"

    try await database.write { db in
      try Stream.insert {
        Stream.Draft(Stream(
          id: streamID, name: "Slow Boring", publisher: "Matthew Yglesias",
          transport: .rss, locator: locator))
      }.execute(db)
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(
          id: rssID, kind: .article, title: "RSS issue", publisher: "Matthew Yglesias",
          createdAt: .distantPast))
      }.execute(db)
      try Artifact.insert {
        Artifact.Draft(Artifact(
          id: UUID(), streamID: streamID, transport: .rss, acquiredAt: .distantPast,
          contentPieceID: rssID))
      }.execute(db)

      let provenance = GmailArtifactProvenance(
        accountID: "jon@example.com", messageID: gmailID.uuidString, threadID: "thread",
        rfcMessageID: nil, listUnsubscribe: nil, listID: "Slow Boring <\(locator)>",
        precedence: "bulk", senderAddress: "Matthew Yglesias <slow@example.com>",
        sendingDomain: "substack.com", dkimDomain: nil, toRecipientCount: 1, ccRecipientCount: 0)
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(
          id: gmailID, kind: .email, title: "Gmail issue", publisher: "Matthew Yglesias",
          emailTreatment: .newsletter, createdAt: .distantPast))
      }.execute(db)
      let provenanceJSON = String(
        data: try JSONEncoder().encode(provenance), encoding: .utf8)
      try Artifact.insert {
        Artifact.Draft(Artifact(
          id: UUID(), transport: .gmail, acquiredAt: .distantPast,
          providerProvenance: provenanceJSON,
          contentPieceID: gmailID))
      }.execute(db)
    }

    let snapshot = try await database.read { db in try CurationRouting.snapshot(in: db) }
    #expect(snapshot.role(for: rssID) == .opinion)
    #expect(snapshot.role(for: gmailID) == .opinion)
    #expect(CurationRouting.role(for: locator) == .opinion)
    #expect(CurationRouting.role(for: "SUBSTACK.COM/SLOWBORING") == .opinion)
  }

  @Test("Multi-artifact pieces resolve once using explicit locator precedence")
  func resolvesMultiArtifactPieceDeterministically() async throws {
    let pieceID = UUID(9_501)
    let streamID = UUID(9_502)

    try await database.write { db in
      try Stream.insert {
        Stream.Draft(Stream(
          id: streamID, name: "Slow Boring", publisher: "Matthew Yglesias",
          transport: .rss, locator: "substack.com/slowboring"))
      }.execute(db)
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(
          id: pieceID, kind: .email, title: "Converged issue", publisher: "Washington Post",
          emailTreatment: .newsletter, createdAt: .distantPast))
      }.execute(db)
      try Artifact.insert {
        Artifact.Draft(Artifact(
          id: UUID(9_503), streamID: streamID, transport: .rss,
          acquiredAt: .distantPast, contentPieceID: pieceID))
      }.execute(db)

      let provenance = GmailArtifactProvenance(
        accountID: "jon@example.com", messageID: "multi-artifact", threadID: "thread",
        rfcMessageID: nil, listUnsubscribe: nil, listID: "Food <list.washingtonpost.com/food>",
        precedence: "bulk", senderAddress: "news@washingtonpost.com",
        sendingDomain: "washingtonpost.com", dkimDomain: nil, toRecipientCount: 1,
        ccRecipientCount: 0)
      let provenanceJSON = String(
        data: try JSONEncoder().encode(provenance), encoding: .utf8)
      try Artifact.insert {
        Artifact.Draft(Artifact(
          id: UUID(9_504), transport: .gmail, acquiredAt: .distantPast,
          providerProvenance: provenanceJSON,
          contentPieceID: pieceID))
      }.execute(db)
    }

    let snapshot = try await database.read { db in try CurationRouting.snapshot(in: db) }
    #expect(snapshot.role(for: pieceID) == .opinion)
    #expect(!snapshot.mutedContentPieceIDs.contains(pieceID))
  }

  @Test("An explicit sub-feed edit persists and changes the next routing snapshot")
  func editableRoutingRuleReroutesPieces() async throws {
    let locator = "list.washingtonpost.com/morning-edit"
    let pieceID = UUID(9_601)

    try await database.write { db in
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(
          id: pieceID, kind: .email, title: "Morning", publisher: "Washington Post",
          emailTreatment: .newsletter, createdAt: .distantPast))
      }.execute(db)
      let provenance = GmailArtifactProvenance(
        accountID: "jon@example.com", messageID: "editable", threadID: "thread",
        rfcMessageID: nil, listUnsubscribe: nil, listID: "Morning <\(locator)>",
        precedence: "bulk", senderAddress: "news@washingtonpost.com",
        sendingDomain: "washingtonpost.com", dkimDomain: nil, toRecipientCount: 1,
        ccRecipientCount: 0)
      let provenanceJSON = String(
        data: try JSONEncoder().encode(provenance), encoding: .utf8)
      try Artifact.insert {
        Artifact.Draft(Artifact(
          id: UUID(9_602), transport: .gmail, acquiredAt: .distantPast,
          providerProvenance: provenanceJSON, contentPieceID: pieceID))
      }.execute(db)

      try StreamOperations.saveRoutingRule(
        ContentRoleRoutingRule(locator: locator, role: .opinion), in: db)
    }

    let initial = try await database.read { db in
      try CurationRouting.snapshot(in: db).role(for: pieceID)
    }
    #expect(initial == .opinion)

    try await database.write { db in
      try StreamOperations.saveRoutingRule(
        ContentRoleRoutingRule(locator: "Morning <\(locator)>", role: .opinion, isMuted: true), in: db)
    }

    let updated = try await database.read { db in
      let snapshot = try CurationRouting.snapshot(in: db)
      return (snapshot.role(for: pieceID), snapshot.mutedContentPieceIDs.contains(pieceID))
    }
    #expect(updated.0 == nil)
    #expect(updated.1)
  }

  @Test("Transactional treatment outranks locator roles and mutes")
  func transactionalRoleWinsOverLocatorRouting() async throws {
    let seededTransactionalID = UUID(9_611)
    let configuredTransactionalID = UUID(9_612)
    let mutedTransactionalID = UUID(9_613)
    let configuredNewsletterID = UUID(9_614)
    let configuredLocator = "capitalone.example.com"
    let mutedLocator = "muted.example.com"

    try await database.write { db in
      for (pieceID, treatment, listID) in [
        (seededTransactionalID, EmailTreatment.transactional,
         "Capital One <e.nordstrom.com>"),
        (configuredTransactionalID, EmailTreatment.transactional,
         "Capital One <\(configuredLocator)>"),
        (mutedTransactionalID, EmailTreatment.transactional,
         "Capital One <\(mutedLocator)>"),
        (configuredNewsletterID, EmailTreatment.newsletter,
         "Capital One <\(configuredLocator)>")
      ] as [(UUID, EmailTreatment, String)] {
        let provenance = GmailArtifactProvenance(
          accountID: "jon@example.com", messageID: pieceID.uuidString, threadID: "thread",
          rfcMessageID: nil, listUnsubscribe: nil, listID: listID, precedence: "bulk",
          senderAddress: "Capital One <alerts@capitalone.com>", sendingDomain: "capitalone.com",
          dkimDomain: nil, toRecipientCount: 1, ccRecipientCount: 0)
        let provenanceJSON = String(
          data: try JSONEncoder().encode(provenance), encoding: .utf8)
        try ContentPiece.insert {
          ContentPiece.Draft(ContentPiece(
            id: pieceID, kind: .email, title: pieceID.uuidString, publisher: "Capital One",
            emailTreatment: treatment, createdAt: .distantPast))
        }.execute(db)
        try Artifact.insert {
          Artifact.Draft(Artifact(
            id: UUID(), transport: .gmail, acquiredAt: .distantPast,
            providerProvenance: provenanceJSON, contentPieceID: pieceID))
        }.execute(db)
      }

      try StreamOperations.saveRoutingRule(
        ContentRoleRoutingRule(locator: configuredLocator, role: .offers), in: db)
      try StreamOperations.saveRoutingRule(
        ContentRoleRoutingRule(locator: mutedLocator, role: .offers, isMuted: true), in: db)
    }

    let values = try await database.read { db in
      let snapshot = try CurationRouting.snapshot(in: db)
      let resolutions = try [
        CurationRouting.resolution(for: seededTransactionalID, in: db),
        CurationRouting.resolution(for: configuredTransactionalID, in: db),
        CurationRouting.resolution(for: mutedTransactionalID, in: db),
        CurationRouting.resolution(for: configuredNewsletterID, in: db),
      ]
      return (
        snapshot,
        resolutions.map(\.role),
        resolutions.map { $0.rule?.isMuted ?? false }
      )
    }

    #expect(values.0.role(for: seededTransactionalID) == .transactional)
    #expect(values.0.role(for: configuredTransactionalID) == .transactional)
    #expect(values.0.role(for: mutedTransactionalID) == .transactional)
    #expect(values.0.role(for: configuredNewsletterID) == .offers)
    #expect(!values.0.mutedContentPieceIDs.contains(mutedTransactionalID))
    #expect(values.1 == [.transactional, .transactional, .transactional, .offers])
    #expect(values.2 == [false, false, true, false])
  }

  @Test("Unconfigured Gmail List-IDs are discovered until explicitly routed")
  func discoversUnconfiguredGmailLocators() async throws {
    let feedMeID = UUID(9_701)
    let vinousID = UUID(9_702)
    let feedMeLocator = "feedme.example.com"
    let vinousLocator = "vinous.example.com"

    try await database.write { db in
      for (pieceID, publisher, listID) in [
        (feedMeID, "Feed Me", "Feed Me <" + feedMeLocator + ">") as (UUID, String, String),
        (vinousID, "Vinous", "Vinous <" + vinousLocator + ">") as (UUID, String, String),
      ] {
        let provenance = GmailArtifactProvenance(
          accountID: "jon@example.com", messageID: pieceID.uuidString, threadID: "thread",
          rfcMessageID: nil, listUnsubscribe: nil, listID: listID, precedence: "bulk",
          senderAddress: "newsletter@" + publisher.lowercased() + ".example.com",
          sendingDomain: "example.com", dkimDomain: nil, toRecipientCount: 1, ccRecipientCount: 0)
        let provenanceJSON = String(
          data: try JSONEncoder().encode(provenance), encoding: .utf8)
        try ContentPiece.insert {
          ContentPiece.Draft(ContentPiece(
            id: pieceID, kind: .email, title: "Issue", publisher: publisher,
            emailTreatment: .newsletter, createdAt: .distantPast))
        }.execute(db)
        try Artifact.insert {
          Artifact.Draft(Artifact(
            id: UUID(), transport: .gmail, acquiredAt: .distantPast,
            providerProvenance: provenanceJSON, contentPieceID: pieceID))
        }.execute(db)
      }
    }

    let initial = try await database.read { db in
      try CurationRouting.snapshot(in: db)
    }
    #expect(initial.discoveredLocators == [
      DiscoveredLocator(locator: feedMeLocator, displayLabel: "Feed Me", pieceCount: 1),
      DiscoveredLocator(locator: vinousLocator, displayLabel: "Vinous", pieceCount: 1),
    ])

    try await database.write { db in
      try StreamOperations.saveRoutingRule(
        ContentRoleRoutingRule(locator: feedMeLocator, role: .grabBag), in: db)
    }

    let updated = try await database.read { db in
      (
        try CurationRouting.snapshot(in: db),
        try CurationRouting.effectiveRules(in: db)
      )
    }
    #expect(updated.0.discoveredLocators == [
      DiscoveredLocator(locator: vinousLocator, displayLabel: "Vinous", pieceCount: 1),
    ])
    #expect(updated.0.role(for: feedMeID) == .grabBag)
    #expect(updated.1.contains {
      $0.locator == feedMeLocator && $0.role == .grabBag && $0.isRouted
    })
  }

  @Test("Promotions defaults to Offers without appearing as a discovered source")
  func promotionsDefaultToOffers() async throws {
    let promotionsID = UUID(9_801)
    let primaryID = UUID(9_802)
    let routedID = UUID(9_803)
    let promotionsLocator = "promos.example.com"
    let primaryLocator = "primary.example.com"
    let routedLocator = "routed-promo.example.com"

    try await database.write { db in
      for (pieceID, locator, category) in [
        (promotionsID, promotionsLocator, GmailInboxCategory.promotions),
        (primaryID, primaryLocator, GmailInboxCategory.primary),
        (routedID, routedLocator, GmailInboxCategory.promotions),
      ] {
        let provenance = GmailArtifactProvenance(
          accountID: "jon@example.com", messageID: pieceID.uuidString, threadID: "thread",
          rfcMessageID: nil, listUnsubscribe: nil, listID: "Offers <\(locator)>",
          precedence: "bulk", senderAddress: "offers@\(locator)", sendingDomain: locator,
          dkimDomain: nil, toRecipientCount: 1, ccRecipientCount: 0,
          inboxCategory: category)
        let json = String(data: try JSONEncoder().encode(provenance), encoding: .utf8)
        try ContentPiece.insert {
          ContentPiece.Draft(ContentPiece(
            id: pieceID, kind: .email, title: locator, publisher: locator,
            emailTreatment: .newsletter, createdAt: .distantPast))
        }.execute(db)
        try Artifact.insert {
          Artifact.Draft(Artifact(
            id: UUID(), transport: .gmail, providerID: "gmail:\(pieceID.uuidString)",
            acquiredAt: .distantPast, providerProvenance: json, contentPieceID: pieceID))
        }.execute(db)
      }
      try StreamOperations.saveRoutingRule(
        ContentRoleRoutingRule(locator: routedLocator, role: .wine), in: db)
    }

    let snapshot = try await database.read { db in try CurationRouting.snapshot(in: db) }
    #expect(snapshot.role(for: promotionsID) == .offers)
    #expect(snapshot.role(for: primaryID) == .forYou)
    #expect(snapshot.role(for: routedID) == .wine)
    #expect(!snapshot.discoveredLocators.contains(where: { $0.locator == promotionsLocator }))
    #expect(snapshot.discoveredLocators.contains(where: { $0.locator == primaryLocator }))
  }

  @Test("Followed Streams, explicit mutes, and transactional treatment outrank Promotions default")
  func promotionsRespectHigherRoutingPriority() async throws {
    let followedID = UUID(9_811)
    let mutedID = UUID(9_812)
    let transactionalID = UUID(9_813)
    let streamID = UUID(9_814)
    let locators = ["followed.example.com", "muted.example.com", "finance.example.com"]
    let stream = Stream(
      id: streamID, name: "Followed newsletter", publisher: "Publisher", transport: .gmail,
      locator: "publisher.example.com", followState: .active)

    try await database.write { db in
      try Stream.insert { Stream.Draft(stream) }.execute(db)
      for (pieceID, locator, treatment) in [
        (followedID, locators[0], EmailTreatment.newsletter),
        (mutedID, locators[1], EmailTreatment.newsletter),
        (transactionalID, locators[2], EmailTreatment.transactional),
      ] {
        let provenance = GmailArtifactProvenance(
          accountID: "jon@example.com", messageID: pieceID.uuidString, threadID: "thread",
          rfcMessageID: nil, listUnsubscribe: nil, listID: "List <\(locator)>",
          precedence: "bulk", senderAddress: "sender@\(locator)", sendingDomain: locator,
          dkimDomain: nil, toRecipientCount: 1, ccRecipientCount: 0,
          inboxCategory: .promotions)
        let provenanceJSON = String(data: try JSONEncoder().encode(provenance), encoding: .utf8)
        try ContentPiece.insert {
          ContentPiece.Draft(ContentPiece(
            id: pieceID, kind: .email, title: locator, publisher: locator,
            emailTreatment: treatment, createdAt: .distantPast))
        }.execute(db)
        try Artifact.insert {
          Artifact.Draft(Artifact(
            id: UUID(), streamID: pieceID == followedID ? streamID : nil,
            transport: .gmail, acquiredAt: .distantPast,
            providerProvenance: provenanceJSON, contentPieceID: pieceID))
        }.execute(db)
      }
      try StreamOperations.saveRoutingRule(
        ContentRoleRoutingRule(locator: locators[1], role: .offers, isMuted: true), in: db)
      try StreamOperations.saveRoutingRule(
        ContentRoleRoutingRule(locator: locators[2], role: .wine), in: db)
    }

    let result = try await database.read { db in
      (
        try CurationRouting.snapshot(in: db),
        try CurationRouting.resolution(for: followedID, in: db).role
      )
    }
    #expect(result.0.role(for: followedID) == .forYou)
    #expect(result.1 == .forYou)
    #expect(result.0.mutedContentPieceIDs.contains(mutedID))
    #expect(result.0.role(for: transactionalID) == .transactional)
  }

  @Test("Transactional-only locators are routed, while mixed locators remain discoverable")
  func transactionalLocatorsDoNotAppearAsUnrouted() async throws {
    let transactionalOnlyID = UUID(9_801)
    let mixedTransactionalID = UUID(9_802)
    let mixedNewsletterID = UUID(9_803)
    let transactionalOnlyLocator = "bank.example.com"
    let mixedLocator = "mixed.example.com"

    try await database.write { db in
      for (pieceID, treatment, listID) in [
        (transactionalOnlyID, EmailTreatment.transactional,
         "Bank <\(transactionalOnlyLocator)>"),
        (mixedTransactionalID, EmailTreatment.transactional, "Mixed <\(mixedLocator)>"),
        (mixedNewsletterID, EmailTreatment.newsletter, "Mixed <\(mixedLocator)>")
      ] as [(UUID, EmailTreatment, String)] {
        let provenance = GmailArtifactProvenance(
          accountID: "jon@example.com", messageID: pieceID.uuidString, threadID: "thread",
          rfcMessageID: nil, listUnsubscribe: nil, listID: listID, precedence: "bulk",
          senderAddress: "alerts@example.com", sendingDomain: "example.com", dkimDomain: nil,
          toRecipientCount: 1, ccRecipientCount: 0)
        let provenanceJSON = String(
          data: try JSONEncoder().encode(provenance), encoding: .utf8)
        try ContentPiece.insert {
          ContentPiece.Draft(ContentPiece(
            id: pieceID, kind: .email, title: "Issue", publisher: "Example",
            emailTreatment: treatment, createdAt: .distantPast))
        }.execute(db)
        try Artifact.insert {
          Artifact.Draft(Artifact(
            id: UUID(), transport: .gmail, acquiredAt: .distantPast,
            providerProvenance: provenanceJSON, contentPieceID: pieceID))
        }.execute(db)
      }
    }

    let snapshot = try await database.read { db in try CurationRouting.snapshot(in: db) }

    #expect(snapshot.discoveredLocators == [
      DiscoveredLocator(
        locator: CurationRouting.canonicalLocator(mixedLocator),
        displayLabel: "Example", pieceCount: 1)
    ])
    #expect(snapshot.role(for: transactionalOnlyID) == .transactional)
    #expect(snapshot.role(for: mixedTransactionalID) == .transactional)
    #expect(snapshot.role(for: mixedNewsletterID) == .forYou)
  }

  @Test("Routing decisions preserve the winning input and explanation sentence")
  func routingDecisionReasons() async throws {
    let artifactID = UUID(9_901)
    func candidate(_ locator: String, _ priority: Int, category: GmailInboxCategory? = nil,
      followed: Bool = false) -> RouteCandidate
    {
      RouteCandidate(
        locator: locator, priority: priority, artifactID: artifactID,
        inboxCategory: category, isFollowedStream: followed)
    }
    func rule(_ locator: String, _ role: ContentRole, muted: Bool = false) -> [String: ContentRoleRoutingRule] {
      [locator: ContentRoleRoutingRule(locator: locator, role: role, isMuted: muted)]
    }

    try await database.write { db in
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(
          id: UUID(9_902), kind: .email, title: "Transactional", publisher: "Bank",
          emailTreatment: .transactional, createdAt: .distantPast))
      }.execute(db)
    }
    let detectorPiece = try await database.read { db in
      try ContentPiece.find(UUID(9_902)).fetchOne(db)
    }
    #expect(routeDecision(for: detectorPiece, candidates: [], rules: [:]) == .transactional(bySenderCorrection: false))
    #expect(routeDecision(
      for: detectorPiece, candidates: [], rules: [:], bySenderCorrection: true
    ) == .transactional(bySenderCorrection: true))

    let followed = routeDecision(
      for: nil,
      candidates: [candidate("stream.example.com", 0, followed: true), candidate("list.example.com", 1)],
      rules: ["stream.example.com": ContentRoleRoutingRule(locator: "stream.example.com", role: .opinion),
        "list.example.com": ContentRoleRoutingRule(locator: "list.example.com", role: .offers)])
    #expect(followed == .rule(locator: "stream.example.com", source: .followedStream, role: .opinion, isJonsEdit: false))

    let listBeatsSender = routeDecision(
      for: nil, candidates: [candidate("sender@example.com", 2), candidate("list.example.com", 1)],
      rules: ["sender@example.com": ContentRoleRoutingRule(locator: "sender@example.com", role: .offers),
        "list.example.com": ContentRoleRoutingRule(locator: "list.example.com", role: .opinion)])
    #expect(listBeatsSender == .rule(locator: "list.example.com", source: .listID, role: .opinion, isJonsEdit: false))
    #expect(routeDecision(
      for: nil, candidates: [candidate("sender@example.com", 2)],
      rules: rule("sender@example.com", .offers)
    ) == .rule(locator: "sender@example.com", source: .sender, role: .offers, isJonsEdit: false))
    #expect(routeDecision(
      for: nil, candidates: [candidate("https://example.com/a", 3)],
      rules: rule("https://example.com/a", .food)
    ) == .rule(locator: "https://example.com/a", source: .url, role: .food, isJonsEdit: false))

    let seededLocator = "list.washingtonpost.com/opinions"
    let seeded = routeDecision(
      for: nil, candidates: [candidate(seededLocator, 1)],
      rules: normalizedSeededRules())
    let edited = routeDecision(
      for: nil, candidates: [candidate(seededLocator, 1)],
      rules: rule(seededLocator, .food), editedRuleLocators: [seededLocator])
    #expect(seeded == .rule(locator: seededLocator, source: .listID, role: .opinion, isJonsEdit: false))
    #expect(edited == .rule(locator: seededLocator, source: .listID, role: .food, isJonsEdit: true))
    #expect(routeDecision(
      for: nil, candidates: [candidate("promo.example.com", 1, category: .promotions)], rules: [:]
    ) == .promotionsDefault)
    #expect(routeDecision(for: nil, candidates: [candidate("plain@example.com", 2)], rules: [:]) == .noRule)
    #expect(routeDecision(
      for: nil, candidates: [candidate("muted.example.com", 1)],
      rules: rule("muted.example.com", .opinion, muted: true)
    ) == .muted(locator: "muted.example.com"))
    #expect(messageInfoSentence(for: edited, section: .food) == "Food, because its List-ID `\(seededLocator)` has a rule you set.")
    #expect(messageInfoSentence(for: .promotionsDefault, section: .offers) == "Offers, because Gmail marked this message as Promotions.")
    #expect(messageInfoSentence(for: .noRule, section: .forYou) == "For you: no rule matches this sender or list.")
    #expect(messageInfoSentence(for: .transactional(bySenderCorrection: true), section: .transactional)
      == "Transactional, because you corrected this sender.")
    #expect(messageInfoSentence(for: .transactional(bySenderCorrection: false), section: .transactional)
      == "Transactional, because the message was classified as transactional.")
    #expect(messageInfoSentence(for: seeded, section: .opinion)
      == "Opinion, because its List-ID `\(seededLocator)` has a seeded rule.")
    #expect(messageInfoSentence(for: followed, section: .opinion)
      == "Opinion, because its followed Stream `stream.example.com` has a seeded rule.")
    #expect(messageInfoSentence(
      for: .rule(locator: "sender@example.com", source: .sender, role: .offers, isJonsEdit: true),
      section: .offers) == "Offers, because its sender `sender@example.com` has a rule you set.")
    #expect(messageInfoSentence(
      for: .rule(locator: "https://example.com/a", source: .url, role: .food, isJonsEdit: false),
      section: .food) == "Food, because its URL `https://example.com/a` has a seeded rule.")
    #expect(messageInfoSentence(for: .muted(locator: "muted.example.com"), section: .forYou)
      == "Muted, because its locator `muted.example.com` has a muted rule.")
  }

  @Test("Message Info uses newest Gmail provenance and legacy Primary fallback")
  func messageInfoLoadsGmailFactsAndSharesSnapshotRole() async throws {
    let pieceID = UUID(9_911)
    let transactionalID = UUID(9_913)
    let promotionsID = UUID(9_914)
    let opinionID = UUID(9_915)
    let opinionLocator = "list.washingtonpost.com/opinions"
    let acquiredAt = Date(timeIntervalSince1970: 9_900)
    let provenance = GmailArtifactProvenance(
      accountID: "jon@example.com", messageID: "message-info", threadID: "thread",
      rfcMessageID: nil, listUnsubscribe: " ", listID: nil, precedence: nil,
      senderAddress: "news@example.com", sendingDomain: "example.com", dkimDomain: nil,
      toRecipientCount: 1, ccRecipientCount: 0)
    let json = String(data: try JSONEncoder().encode(provenance), encoding: .utf8)
    try await database.write { db in
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(
          id: pieceID, kind: .email, title: "Letter", creator: "News <news@example.com>",
          publisher: "News", publishedAt: nil, emailTreatment: .newsletter,
          createdAt: .distantPast))
      }.execute(db)
      try Artifact.insert {
        Artifact.Draft(Artifact(
          id: UUID(9_912), transport: .gmail, acquiredAt: acquiredAt,
          providerProvenance: json, contentPieceID: pieceID))
      }.execute(db)
      for (id, treatment, category) in [
        (transactionalID, EmailTreatment.transactional, GmailInboxCategory.primary),
        (promotionsID, EmailTreatment.newsletter, GmailInboxCategory.promotions),
      ] {
        let otherProvenance = GmailArtifactProvenance(
          accountID: "jon@example.com", messageID: id.uuidString, threadID: "thread",
          rfcMessageID: nil, listUnsubscribe: nil, listID: nil, precedence: nil,
          senderAddress: "sender-\(id.uuidString)@example.com", sendingDomain: "example.com",
          dkimDomain: nil, toRecipientCount: 1, ccRecipientCount: 0, inboxCategory: category)
        let otherJSON = String(data: try JSONEncoder().encode(otherProvenance), encoding: .utf8)
        try ContentPiece.insert {
          ContentPiece.Draft(ContentPiece(
            id: id, kind: .email, title: id.uuidString,
            creator: id == transactionalID ? "Sender <transactional@example.com>" : nil,
            publisher: "Sender",
            emailTreatment: treatment, createdAt: .distantPast))
        }.execute(db)
        try Artifact.insert {
          Artifact.Draft(Artifact(
            id: UUID(), transport: .gmail, acquiredAt: acquiredAt,
            providerProvenance: otherJSON, contentPieceID: id))
        }.execute(db)
        if id == transactionalID {
          try EmailSenderTreatmentOverride.insert {
            EmailSenderTreatmentOverride.Draft(EmailSenderTreatmentOverride(
              senderKey: "transactional@example.com", treatment: .transactional))
          }.execute(db)
        }
      }
      let opinionProvenance = GmailArtifactProvenance(
        accountID: "jon@example.com", messageID: opinionID.uuidString, threadID: "thread",
        rfcMessageID: nil, listUnsubscribe: nil, listID: "Opinion <\(opinionLocator)>",
        precedence: "bulk", senderAddress: "editor@example.com", sendingDomain: "example.com",
        dkimDomain: nil, toRecipientCount: 1, ccRecipientCount: 0)
      let opinionJSON = String(data: try JSONEncoder().encode(opinionProvenance), encoding: .utf8)
      try ContentPiece.insert {
        ContentPiece.Draft(ContentPiece(
          id: opinionID, kind: .email, title: "Opinion", publisher: "Washington Post",
          emailTreatment: .newsletter, createdAt: .distantPast))
      }.execute(db)
      try Artifact.insert {
        Artifact.Draft(Artifact(
          id: UUID(), transport: .gmail, acquiredAt: acquiredAt,
          providerProvenance: opinionJSON, contentPieceID: opinionID))
      }.execute(db)
      try StreamOperations.saveRoutingRule(
        ContentRoleRoutingRule(locator: opinionLocator, role: .food), in: db)
    }

    let values = try await database.read { db in
      let snapshot = try CurationRouting.snapshot(in: db)
      let explanationAgrees = try [pieceID, transactionalID, promotionsID, opinionID].allSatisfy { id in
        try CurationRouting.explanation(for: id, in: db).role == snapshot.role(for: id)
      }
      return (
        try MessageInfo.load(for: pieceID, in: db), snapshot, explanationAgrees,
        try CurationRouting.explanation(for: transactionalID, in: db),
        try CurationRouting.explanation(for: opinionID, in: db))
    }
    let info = try #require(values.0)
    #expect(info.senderName == "News")
    #expect(info.senderAddress == "news@example.com")
    #expect(info.listID == nil)
    #expect(info.gmailCategory == .primary)
    #expect(!info.hasListUnsubscribe)
    #expect(info.arrivedAt == acquiredAt)
    #expect(info.section == values.1.role(for: pieceID))
    #expect(values.2)
    #expect(info.explanation == .noRule)
    #expect(info.whySentence == "For you: no rule matches this sender or list.")
    #expect(values.3 == .transactional(bySenderCorrection: true))
    #expect(values.4 == .rule(
      locator: opinionLocator, source: .listID, role: .food, isJonsEdit: true))
  }
}
