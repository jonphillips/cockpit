import Foundation

extension MorningPrep {
  /// Returns only on an inactive-to-active transition, including the initial foreground arrival.
  public func foregroundDidChange(isActive: Bool) async {
    guard isActive, !sceneWasActive else {
      sceneWasActive = isActive
      return
    }
    sceneWasActive = true
    _ = await run(.init(trigger: .open))
  }
}
