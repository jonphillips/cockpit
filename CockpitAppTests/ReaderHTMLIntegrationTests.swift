@testable import Cockpit
import Testing

struct ReaderHTMLIntegrationTests {
  @Test("App test target can use the CockpitCore reader HTML pass")
  func appTargetUsesCoreHTMLPass() {
    let result = TodayOriginalReaderConfiguration.sanitizedHTML("<script>unsafe()</script><p>Letter</p>")
    #expect(result.html.contains("Letter"))
    #expect(result.blockingReport.scriptsRemoved == 1)
  }
}
