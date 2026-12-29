import Dependencies

public struct BackgroundTimeClient: Sendable {
  public var run: @MainActor @Sendable (
    _ name: String, _ work: @escaping @MainActor () async -> Void
  ) async -> Void

  public init(
    run: @escaping @MainActor @Sendable (
      _ name: String, _ work: @escaping @MainActor () async -> Void
    ) async -> Void
  ) {
    self.run = run
  }
}

extension BackgroundTimeClient: DependencyKey {
  public static let liveValue = Self { _, work in await work() }
  public static let testValue = liveValue
}

extension DependencyValues {
  public var backgroundTime: BackgroundTimeClient {
    get { self[BackgroundTimeClient.self] }
    set { self[BackgroundTimeClient.self] = newValue }
  }
}

@MainActor
func withBackgroundTime(
  _ name: String, work: @escaping @MainActor () async -> Void
) async {
  @Dependency(\.backgroundTime) var backgroundTime
  await backgroundTime.run(name, work)
}
