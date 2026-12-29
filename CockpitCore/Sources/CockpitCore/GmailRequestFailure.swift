import Foundation

/// A token failure precedes the Gmail request, even when sign-in used the network.
public struct GmailTokenFailure: LocalizedError, Sendable {
  public let underlying: any Error
  public init(_ underlying: any Error) { self.underlying = underlying }
  public var errorDescription: String? { underlying.localizedDescription }
}

/// The first request may have landed even though its retry failed definitively.
struct GmailUncertainFailure: LocalizedError {
  let underlying: any Error
  var errorDescription: String? { underlying.localizedDescription }
}

public enum GmailRequestFailure {
  public static func mayHaveReachedGmail(_ error: any Error) -> Bool {
    if error is GmailUncertainFailure { return true }
    if error is GmailTokenFailure { return false }
    if let error = error as? URLError {
      return [.networkConnectionLost, .timedOut, .cancelled, .badServerResponse, .cannotParseResponse].contains(error.code)
    }
    if let error = error as? GmailDispositionError {
      return error.status == -1 || (500...599).contains(error.status)
    }
    if let error = error as? GmailReplyAPIError {
      return error.mayHaveReachedGmail
    }
    return false
  }
}
