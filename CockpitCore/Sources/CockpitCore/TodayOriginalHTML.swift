import Foundation

public struct EmailHTMLBlockingReport: Equatable, Sendable {
  public let scriptsRemoved: Int
  public let trackingPixelsRemoved: Int
  public let trackerDomainLoadsRemoved: Int
  public let trackerDomains: [String]

  public init(
    scriptsRemoved: Int = 0, trackingPixelsRemoved: Int = 0,
    trackerDomainLoadsRemoved: Int = 0, trackerDomains: [String] = []
  ) {
    self.scriptsRemoved = scriptsRemoved
    self.trackingPixelsRemoved = trackingPixelsRemoved
    self.trackerDomainLoadsRemoved = trackerDomainLoadsRemoved
    self.trackerDomains = trackerDomains
  }

  public var hasRemovals: Bool {
    scriptsRemoved > 0 || trackingPixelsRemoved > 0 || trackerDomainLoadsRemoved > 0
  }
}

public enum TodayOriginalHTML {
  public struct SanitizedHTML: Equatable, Sendable {
    public let html: String
    public let designWidth: Double?
    public let presentationKind: EmailPresentation.Kind
    public let supportsDarkAppearance: Bool
    public let paintsOwnBackground: Bool
    public let blockingReport: EmailHTMLBlockingReport
  }

  public static let fitZoomStyleID = "cockpit-email-fit"

  public static func sanitizedForWebView(
    _ rawHTML: String, adjustmentStep: Int = 0, loadRemoteContent: Bool = true
  ) -> SanitizedHTML {
    sanitizedForWebView(
      rawHTML, adjustmentStep: adjustmentStep, loadRemoteContent: loadRemoteContent,
      knownTrackerDomains: TrackerDomainList.domains)
  }

  static func sanitizedForWebView(
    _ rawHTML: String, adjustmentStep: Int = 0, loadRemoteContent: Bool = true,
    knownTrackerDomains: Set<String>
  ) -> SanitizedHTML {
    sanitizeTodayOriginalHTML(
      rawHTML, adjustmentStep: adjustmentStep, loadRemoteContent: loadRemoteContent,
      knownTrackerDomains: knownTrackerDomains)
  }
}
