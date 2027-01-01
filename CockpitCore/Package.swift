// swift-tools-version: 6.2

import PackageDescription

let package = Package(
  name: "CockpitCore",
  platforms: [.iOS("27.0"), .macOS("26.0")],
  products: [
    .library(name: "CockpitCore", targets: ["CockpitCore"]),
    .executable(name: "JudgmentFixtureHarvest", targets: ["JudgmentFixtureHarvest"]),
    .executable(name: "GmailFixtureToken", targets: ["GmailFixtureToken"]),
    .library(name: "GmailDesktopAuth", targets: ["GmailDesktopAuth"]),
    .library(name: "OfferWatchSupport", targets: ["OfferWatchSupport"]),
    .executable(name: "OfferWatch", targets: ["OfferWatch"]),
  ],
  dependencies: [
    .package(path: "../../jon-platform/Vendor/sqlite-data"),
    .package(url: "https://github.com/pointfreeco/swift-sharing", from: "2.0.0"),
    .package(url: "https://github.com/pointfreeco/swift-dependencies", from: "1.0.0"),
    .package(url: "https://github.com/pointfreeco/swift-structured-queries", from: "0.31.0"),
    .package(path: "../../jon-platform/packages/ChatAccessKit"),
    .package(path: "../../jon-platform/packages/CloudSyncKit"),
    .package(path: "../../jon-platform/packages/LLMClientKit"),
    .package(path: "../../jon-platform/packages/MapPlacesKit"),
    .package(url: "https://github.com/pointfreeco/swift-custom-dump", from: "1.0.0"),
    .package(url: "https://github.com/scinfu/SwiftSoup", from: "2.13.9"),
  ],
  targets: [
    .target(
      name: "CockpitCore",
      dependencies: [
        .product(name: "ChatAccessKit", package: "ChatAccessKit"),
        .product(name: "CloudSyncKit", package: "CloudSyncKit"),
        .product(name: "Dependencies", package: "swift-dependencies"),
        .product(name: "LLMClientKit", package: "LLMClientKit"),
        .product(name: "MapPlacesKit", package: "MapPlacesKit"),
        .product(name: "SQLiteData", package: "sqlite-data"),
        .product(name: "Sharing", package: "swift-sharing"),
        .product(name: "StructuredQueries", package: "swift-structured-queries"),
        .product(name: "SwiftSoup", package: "SwiftSoup"),
      ],
      resources: [.process("Resources")]
    ),
    .target(name: "JudgmentFixtureSupport"),
    .executableTarget(
      name: "JudgmentFixtureHarvest",
      dependencies: [
        "CockpitCore",
        "JudgmentFixtureSupport",
      ],
      resources: [.copy("Labeler.html")]
    ),
    // A Mac-only OAuth helper (system frameworks only — no CockpitCore/app dependency) that mints a
    // short-lived Gmail access token for the harvest. Never shipped, never on a launch path.
    .target(name: "GmailDesktopAuth"),
    .executableTarget(name: "GmailFixtureToken", dependencies: ["GmailDesktopAuth"]),
    .target(
      name: "OfferWatchSupport",
      dependencies: ["CockpitCore", "GmailDesktopAuth", .product(name: "LLMClientKit", package: "LLMClientKit")]
    ),
    .executableTarget(name: "OfferWatch", dependencies: ["OfferWatchSupport", "GmailDesktopAuth"]),
    .testTarget(
      name: "CockpitCoreTests",
      dependencies: [
        "CockpitCore",
        "OfferWatchSupport",
        "JudgmentFixtureSupport",
        .product(name: "ChatAccessKit", package: "ChatAccessKit"),
        .product(name: "CustomDump", package: "swift-custom-dump"),
        .product(name: "DependenciesTestSupport", package: "swift-dependencies"),
      ],
      resources: [.copy("Fixtures")]
    ),
  ]
)
