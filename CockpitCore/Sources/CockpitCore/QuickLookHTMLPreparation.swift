import Foundation

/// Serializes publication of off-main HTML preparation. The caller owns the web view.
@MainActor
public final class QuickLookHTMLPreparation {
  public typealias Sanitize = @Sendable (QuickLookHTMLRequest) -> TodayOriginalHTML.SanitizedHTML

  private let sanitize: Sanitize
  private var current: QuickLookHTMLRequest?
  private var generation = UUID()

  public init(sanitize: @escaping Sanitize = {
    TodayOriginalHTML.sanitizedForWebView($0.rawHTML, adjustmentStep: $0.adjustmentStep)
  }) {
    self.sanitize = sanitize
  }

  public func invalidate() {
    generation = UUID()
    current = nil
  }

  public func prepare(_ request: QuickLookHTMLRequest) async -> TodayOriginalHTML.SanitizedHTML? {
    guard current != request else { return nil }
    current = request
    generation = UUID()
    let token = generation
    let sanitize = sanitize
    let result = await Task.detached(priority: .userInitiated) { sanitize(request) }.value
    guard generation == token else { return nil }
    return result
  }
}
