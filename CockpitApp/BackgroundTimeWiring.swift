import CockpitCore
import UIKit

@MainActor
private final class BackgroundTask {
  private var id: UIBackgroundTaskIdentifier = .invalid

  func begin(_ name: String) {
    id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
      MainActor.assumeIsolated { self?.end() }
    }
  }

  func end() {
    guard id != .invalid else { return }
    UIApplication.shared.endBackgroundTask(id)
    id = .invalid
  }
}

enum BackgroundTimeWiring {
  static let client = BackgroundTimeClient { name, work in
    let task = BackgroundTask()
    task.begin(name)
    defer { task.end() }
    await work()
  }
}
