/// A sleep a test fires itself. `waitUntilEntered()` proves the sleep has begun, so a timeout can't fire
/// before the code under test is waiting on it.
actor ManualSleep {
  private var entered = false
  private var fired = false
  private var enteredWaiters: [CheckedContinuation<Void, Never>] = []
  private var fireWaiters: [CheckedContinuation<Void, Never>] = []

  func sleep(_ duration: Duration) async throws {
    entered = true
    enteredWaiters.forEach { $0.resume() }
    enteredWaiters.removeAll()
    if !fired {
      await withCheckedContinuation { fireWaiters.append($0) }
    }
    try Task.checkCancellation()
  }

  func waitUntilEntered() async {
    if entered { return }
    await withCheckedContinuation { enteredWaiters.append($0) }
  }

  func fire() {
    fired = true
    fireWaiters.forEach { $0.resume() }
    fireWaiters.removeAll()
  }
}
