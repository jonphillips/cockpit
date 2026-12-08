@testable import CockpitCore
import Foundation
import Testing

struct TodayOriginalHTMLTests {
  @Test("EasyPrivacy parser keeps only plain domain rules and allowed options")
  func parsesEasyPrivacyDomainRules() {
    let parsed = TrackerDomainList.parseEasyPrivacy("""
      ||z.example^
      ||third.example^$third-party
      ||image.example^$image
      ||combo.example^$image,third-party
      ||path.example^/pixel
      @@||exception.example^
      ||option.example^$script
      ||duplicate.example^
      ||duplicate.example^
      ||127.0.0.1^
      """)
    #expect(parsed == ["combo.example", "duplicate.example", "image.example", "third.example", "z.example"])
  }

  @Test("Tracker host matching uses domain boundaries and rejects IP or missing hosts")
  func matchesTrackerHosts() {
    let domains: Set<String> = ["list-manage.com"]
    #expect(TrackerDomainList.trackerDomain(in: "https://list-manage.com/pixel", domains: domains) == "list-manage.com")
    #expect(TrackerDomainList.trackerDomain(in: "https://images.list-manage.com/pixel", domains: domains) == "list-manage.com")
    #expect(TrackerDomainList.trackerDomain(in: "https://notlist-manage.com/pixel", domains: domains) == nil)
    #expect(TrackerDomainList.trackerDomain(in: "https://127.0.0.1/pixel", domains: domains) == nil)
    #expect(TrackerDomainList.trackerDomain(in: "/pixel", domains: domains) == nil)
    #expect(TrackerDomainList.trackerDomain(in: "https://analytics.google.com/pixel") == "analytics.google.com")
  }

  @Test("Tracker host matching reports the most specific listed domain")
  func matchesMostSpecificTrackerDomain() {
    let domains: Set<String> = ["track.example", "pixel.track.example"]
    #expect(TrackerDomainList.trackerDomain(in: "https://a.pixel.track.example/p", domains: domains)
      == "pixel.track.example")
    #expect(TrackerDomainList.trackerDomain(in: "//cdn.track.example/p", domains: domains) == "track.example")
    #expect(TrackerDomainList.trackerDomain(in: "https://TRACK.example./p", domains: domains) == "track.example")
    #expect(TrackerDomainList.trackerDomain(in: "https://example/p", domains: domains) == nil)
  }

  @Test("Viewport sanitization replaces existing tags with one device-width tag")
  func replacesViewport() {
    let sanitized = TodayOriginalHTML.sanitizedForWebView("""
      <html><head><meta name="viewport" content="width=980"><meta name="viewport" content="initial-scale=2"></head>
      <body><p>Newsletter body</p></body></html>
      """).html
    #expect(sanitized.lowercased().components(separatedBy: "name=\"viewport\"").count - 1 == 1)
    #expect(sanitized.contains("width=device-width, initial-scale=1"))
    #expect(!sanitized.contains("width=980"))
    #expect(!sanitized.contains("initial-scale=2"))
  }

  @Test("Viewport sanitization adds a tag when the document has none")
  func addsViewport() {
    let sanitized = TodayOriginalHTML.sanitizedForWebView(
      "<html><body><p>Newsletter body</p></body></html>").html
    #expect(sanitized.lowercased().components(separatedBy: "name=\"viewport\"").count - 1 == 1)
    #expect(sanitized.contains("width=device-width, initial-scale=1"))
  }

  @Test("A fixed-width email gets the fit-zoom stylesheet last in the head")
  func appendsFitZoomForFixedWidth() throws {
    let result = TodayOriginalHTML.sanitizedForWebView("""
      <html><head><style>p { color: black; }</style></head>
      <body><table width="600"><tr><td><p>Newsletter body</p></td></tr></table></body></html>
      """)
    let html = result.html
    let fitStyle = try #require(html.range(of: "id=\"\(TodayOriginalHTML.fitZoomStyleID)\""))
    let emailStyle = try #require(html.range(of: "p { color: black; }"))
    let headEnd = try #require(html.range(of: "</head>"))
    #expect(result.designWidth == 600)
    #expect(emailStyle.lowerBound < fitStyle.lowerBound)
    let fitStyleToHeadEnd = html[fitStyle.upperBound..<headEnd.lowerBound]
    let fitStyleClose = try #require(fitStyleToHeadEnd.range(of: "</style>"))
    #expect(fitStyleToHeadEnd[..<fitStyleClose.lowerBound].contains("html { zoom: 0.50; }"))
    #expect(fitStyleToHeadEnd[fitStyleClose.upperBound...]
      .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
  }

  @Test("A fluid email gets no fit-zoom stylesheet")
  func skipsFitZoomForFluidEmail() {
    let result = TodayOriginalHTML.sanitizedForWebView(
      "<html><body><table width='100%'><tr><td><p>Newsletter body</p></td></tr></table></body></html>")
    #expect(result.designWidth == nil)
    #expect(!result.html.contains(TodayOriginalHTML.fitZoomStyleID))
  }

  @Test("Reader removes tracker loads and reports each distinct blocked domain")
  func removesTrackerLoadsFromAllSupportedHTMLLocations() {
    let html = """
      <html><head>
        <script>window.bad = true</script>
        <link rel="stylesheet" href="https://track.example/theme.css">
        <style>.a{background:url('https://sub.track.example/bg.png')}</style>
      </head><body>
        <img id="pixel" width="1" height="1" src="https://track.example/p.gif">
        <img id="src-tracker" src="https://track.example/removed.png">
        <img id="mixed" src="https://design.example/hero.png" srcset="https://track.example/blocked.png 1x, https://design.example/hero@2x.png 2x">
        <img id="design" src="https://design.example/logo.png" alt="Design">
        <div style="background-image:url(https://track.example/inline.png)"></div>
        <table background="https://track.example/background.png"></table>
      </body></html>
      """
    let result = TodayOriginalHTML.sanitizedForWebView(
      html, knownTrackerDomains: ["track.example"])
    let sanitized = result.html

    #expect(!sanitized.contains("window.bad"))
    #expect(!sanitized.contains("theme.css"))
    #expect(!sanitized.contains("bg.png"))
    #expect(!sanitized.contains("removed.png"))
    #expect(!sanitized.contains("blocked.png"))
    #expect(!sanitized.contains("inline.png"))
    #expect(!sanitized.contains("background.png"))
    #expect(sanitized.contains("https://design.example/hero.png"))
    #expect(sanitized.contains("https://design.example/hero@2x.png 2x"))
    #expect(sanitized.contains("https://design.example/logo.png"))
    #expect(result.blockingReport == EmailHTMLBlockingReport(
      scriptsRemoved: 1, trackingPixelsRemoved: 1,
      trackerDomainLoadsRemoved: 6, trackerDomains: ["track.example"]))
  }

  @Test("A tracker pixel on a listed domain counts as a pixel only")
  func trackerPixelCountsOnce() {
    let result = TodayOriginalHTML.sanitizedForWebView(
      "<img width='1' height='1' src='https://track.example/pixel.gif'>",
      knownTrackerDomains: ["track.example"])
    #expect(result.blockingReport.scriptsRemoved == 0)
    #expect(result.blockingReport.trackingPixelsRemoved == 1)
    #expect(result.blockingReport.trackerDomainLoadsRemoved == 0)
    #expect(result.blockingReport.trackerDomains == ["track.example"])
  }

  @Test("A plain letter with no remote content reports nothing removed")
  func plainLetterReportsNoRemovals() {
    let result = TodayOriginalHTML.sanitizedForWebView(
      "<html><body><p>Hello, Jon.</p><img src='cid:logo'></body></html>",
      knownTrackerDomains: ["track.example"])
    #expect(result.html.contains("Hello, Jon."))
    #expect(!result.blockingReport.hasRemovals)
    #expect(result.blockingReport == EmailHTMLBlockingReport())
  }

  @Test("Original HTML still removes scripts and pixels and adds the fit zoom style")
  func retainsExistingSanitizationBehavior() {
    let result = TodayOriginalHTML.sanitizedForWebView("""
      <html><head><style>p{color:black}</style></head><body>
      <table width="600"><tr><td>Hello</td></tr></table>
      <img width="1" height="1" src="https://design.example/px.gif">
      <script>unsafe()</script></body></html>
      """)
    #expect(!result.html.contains("unsafe()"))
    #expect(!result.html.contains("px.gif"))
    #expect(result.html.contains(TodayOriginalHTML.fitZoomStyleID))
    #expect(result.blockingReport.scriptsRemoved == 1)
    #expect(result.blockingReport.trackingPixelsRemoved == 1)
  }
}
