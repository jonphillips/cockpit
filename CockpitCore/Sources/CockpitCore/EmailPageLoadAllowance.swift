/// Admits one navigation for each page the app itself loads into an email web view, and no others.
/// It counts because a cold web process can ask about a blank page only after the email that
/// replaces it was requested; a single flag would then be spent on the blank and refuse the email.
public struct EmailPageLoadAllowance: Equatable, Sendable {
  private var pending = 0

  public init() {}

  public mutating func expectLoad() { pending += 1 }

  public mutating func admit(isAppLoad: Bool) -> Bool {
    guard isAppLoad, pending > 0 else { return false }
    pending -= 1
    return true
  }

  /// The web process ended, so loads it never asked about won't arrive.
  public mutating func reset() { pending = 0 }
}
