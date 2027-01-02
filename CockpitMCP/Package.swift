// swift-tools-version: 6.2
import PackageDescription

// The read-only chat helper (jon-platform ADR-0007 Amendment 1, ADR-0009). macOS only, so
// MCPServerKit stays out of the app's package graph.
let package = Package(
  name: "CockpitMCP",
  platforms: [.macOS(.v26)],
  products: [.executable(name: "cockpit-mcp", targets: ["CockpitMCP"])],
  dependencies: [
    .package(path: "../CockpitCore"),
    .package(path: "../../jon-platform/packages/ChatAccessKit"),
    .package(path: "../../jon-platform/packages/LLMHandoffKit"),
    .package(path: "../../jon-platform/packages/MCPServerKit"),
  ],
  targets: [
    .target(name: "CockpitMCPServer", dependencies: [
      .product(name: "CockpitCore", package: "CockpitCore"),
      .product(name: "ChatAccessKit", package: "ChatAccessKit"),
      .product(name: "LLMHandoffKit", package: "LLMHandoffKit"),
      .product(name: "MCPServerKit", package: "MCPServerKit"),
    ]),
    .testTarget(name: "CockpitMCPTests", dependencies: [
      "CockpitMCPServer",
      .product(name: "CockpitCore", package: "CockpitCore"),
      .product(name: "ChatAccessKit", package: "ChatAccessKit"),
      .product(name: "MCPServerKit", package: "MCPServerKit"),
    ]),
    .executableTarget(name: "CockpitMCP", dependencies: [
      "CockpitMCPServer",
      .product(name: "ChatAccessKit", package: "ChatAccessKit"),
      .product(name: "MCPServerKit", package: "MCPServerKit"),
    ]),
  ],
  swiftLanguageModes: [.v6]
)
