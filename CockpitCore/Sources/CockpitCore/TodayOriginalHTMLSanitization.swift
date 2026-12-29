import Foundation
import SwiftSoup

func sanitizeTodayOriginalHTML(
  _ rawHTML: String, adjustmentStep: Int, loadRemoteContent: Bool,
  knownTrackerDomains: Set<String>
) -> TodayOriginalHTML.SanitizedHTML {
  guard let document = try? SwiftSoup.parse(rawHTML) else {
    return TodayOriginalHTML.SanitizedHTML(
      html: rawHTML, designWidth: nil, presentationKind: .letter,
      supportsDarkAppearance: false, paintsOwnBackground: false,
      blockingReport: EmailHTMLBlockingReport())
  }
  let scripts = (try? document.select("script").array()) ?? []
  scripts.forEach { _ = try? $0.remove() }
  normalizeEmailViewport(in: document)
  let presentationKind = EmailPresentation.kind(in: document)
  let designWidth: Double? = if case let .designed(width) = presentationKind { width } else { nil }
  appendEmailFitZoom(to: document, designWidth: designWidth, adjustmentStep: adjustmentStep)

  var trackerDomains = Set<String>()
  let (pixelsRemoved, imageLoadsRemoved) = blockEmailImages(
    in: document, loadRemoteContent: loadRemoteContent,
    knownTrackerDomains: knownTrackerDomains, trackerDomains: &trackerDomains)
  let otherLoadsRemoved = loadRemoteContent
    ? blockEmailTrackerResources(
      in: document, knownTrackerDomains: knownTrackerDomains, trackerDomains: &trackerDomains)
    : 0
  if !loadRemoteContent { removeRemoteEmailContent(from: document) }

  return TodayOriginalHTML.SanitizedHTML(
    html: (try? document.html()) ?? rawHTML,
    designWidth: designWidth,
    presentationKind: presentationKind,
    supportsDarkAppearance: EmailPresentation.supportsDarkAppearance(in: document),
    paintsOwnBackground: EmailPresentation.paintsOwnBackground(in: document),
    blockingReport: EmailHTMLBlockingReport(
      scriptsRemoved: scripts.count, trackingPixelsRemoved: pixelsRemoved,
      trackerDomainLoadsRemoved: imageLoadsRemoved + otherLoadsRemoved,
      trackerDomains: trackerDomains.sorted()))
}

private func blockEmailImages(
  in document: SwiftSoup.Document, loadRemoteContent: Bool,
  knownTrackerDomains: Set<String>, trackerDomains: inout Set<String>
) -> (pixels: Int, trackerLoads: Int) {
  var pixels = 0
  var trackerLoads = 0
  for image in (try? document.select("img").array()) ?? [] {
    if ((try? image.attr("loading")) ?? "").caseInsensitiveCompare("lazy") == .orderedSame {
      _ = try? image.removeAttr("loading")
    }
    if EmailImageSignals.isTrackingPixel(image) {
      if let source = try? image.attr("src"),
        let domain = TrackerDomainList.trackerDomain(in: source, domains: knownTrackerDomains) {
        trackerDomains.insert(domain)
      }
      pixels += 1
      _ = try? image.remove()
      continue
    }
    guard loadRemoteContent else { continue }
    if let source = try? image.attr("src"),
      let domain = TrackerDomainList.trackerDomain(in: source, domains: knownTrackerDomains) {
      trackerDomains.insert(domain)
      trackerLoads += 1
      _ = try? image.remove()
      continue
    }
    guard let srcset = try? image.attr("srcset"), !srcset.isEmpty else { continue }
    let candidates = srcset.split(separator: ",", omittingEmptySubsequences: false)
    var removedTrackerCandidate = false
    let kept = candidates.compactMap { candidate -> String? in
      let value = String(candidate).trimmingCharacters(in: .whitespacesAndNewlines)
      guard let url = value.split(whereSeparator: \.isWhitespace).first.map(String.init),
        let domain = TrackerDomainList.trackerDomain(in: url, domains: knownTrackerDomains)
      else { return String(candidate) }
      trackerDomains.insert(domain)
      trackerLoads += 1
      removedTrackerCandidate = true
      return nil
    }
    guard removedTrackerCandidate else { continue }
    if kept.isEmpty { _ = try? image.remove() }
    else { _ = try? image.attr("srcset", kept.joined(separator: ",")) }
  }
  return (pixels, trackerLoads)
}

private func blockEmailTrackerResources(
  in document: SwiftSoup.Document, knownTrackerDomains: Set<String>,
  trackerDomains: inout Set<String>
) -> Int {
  var removed = 0
  for link in (try? document.select("link[href]").array()) ?? [] {
    let rel = ((try? link.attr("rel")) ?? "").lowercased().split(whereSeparator: \.isWhitespace)
    guard rel.contains("stylesheet"), let href = try? link.attr("href"),
      let domain = TrackerDomainList.trackerDomain(in: href, domains: knownTrackerDomains)
    else { continue }
    trackerDomains.insert(domain)
    removed += 1
    _ = try? link.remove()
  }
  for style in (try? document.select("style").array()) ?? [] {
    guard let css = try? style.html() else { continue }
    let transformed = replaceTrackerURLs(in: css, knownTrackerDomains: knownTrackerDomains) {
      trackerDomains.insert($0)
      removed += 1
    }
    if transformed != css { _ = try? style.html(transformed) }
  }
  removed += blockInlineEmailStyles(
    in: document, knownTrackerDomains: knownTrackerDomains, trackerDomains: &trackerDomains)
  return removed
}

private func blockInlineEmailStyles(
  in document: SwiftSoup.Document, knownTrackerDomains: Set<String>,
  trackerDomains: inout Set<String>
) -> Int {
  var removed = 0
  for element in (try? document.select("[style]").array()) ?? [] {
    guard let css = try? element.attr("style") else { continue }
    let transformed = replaceTrackerURLs(in: css, knownTrackerDomains: knownTrackerDomains) {
      trackerDomains.insert($0)
      removed += 1
    }
    if transformed != css { _ = try? element.attr("style", transformed) }
  }
  for element in (try? document.select("[background]").array()) ?? [] {
    guard let background = try? element.attr("background"),
      let domain = TrackerDomainList.trackerDomain(in: background, domains: knownTrackerDomains)
    else { continue }
    trackerDomains.insert(domain)
    removed += 1
    _ = try? element.removeAttr("background")
  }
  return removed
}

private func replaceTrackerURLs(
  in text: String, knownTrackerDomains: Set<String>, onMatch: (String) -> Void
) -> String {
  guard let regex = try? NSRegularExpression(
    pattern: #"(?i)url\(\s*(['\"]?)([^)'\"]+)\1\s*\)"#)
  else { return text }
  let range = NSRange(text.startIndex..<text.endIndex, in: text)
  let matches = regex.matches(in: text, range: range)
  var result = text
  for match in matches.reversed() {
    guard let urlRange = Range(match.range(at: 2), in: result) else { continue }
    let url = String(result[urlRange]).trimmingCharacters(in: .whitespacesAndNewlines)
    guard let domain = TrackerDomainList.trackerDomain(in: url, domains: knownTrackerDomains),
      let fullRange = Range(match.range, in: result)
    else { continue }
    onMatch(domain)
    result.replaceSubrange(fullRange, with: "none")
  }
  return result
}

private func normalizeEmailViewport(in document: SwiftSoup.Document) {
  let tags = (try? document.select("meta[name]").array()) ?? []
  for meta in tags where ((try? meta.attr("name")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    .caseInsensitiveCompare("viewport") == .orderedSame {
    _ = try? meta.remove()
  }
  guard let viewport = try? document.createElement("meta") else { return }
  _ = try? viewport.attr("name", "viewport")
  _ = try? viewport.attr(
    "content", "width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no")
  if let head = document.head() { _ = try? head.appendChild(viewport) }
  else { _ = try? document.prependChild(viewport) }
}

private func appendEmailFitZoom(
  to document: SwiftSoup.Document, designWidth: Double?, adjustmentStep: Int
) {
  guard let css = EmailFitZoom.stylesheet(designWidth: designWidth, adjustmentStep: adjustmentStep),
    let head = document.head(), let style = try? document.createElement("style")
  else { return }
  _ = try? style.attr("id", TodayOriginalHTML.fitZoomStyleID)
  _ = try? style.html(css)
  _ = try? head.appendChild(style)
}

private func removeRemoteEmailContent(from document: SwiftSoup.Document) {
  for image in (try? document.select("img").array()) ?? [] {
    _ = try? image.removeAttr("src")
    _ = try? image.removeAttr("srcset")
  }
  for link in (try? document.select("link[href]").array()) ?? [] { _ = try? link.removeAttr("href") }
  guard let regex = try? NSRegularExpression(pattern: #"(?i)url\(\s*(['\"]?)(?:https?:)?//[^)]*\)"#)
  else { return }
  for style in (try? document.select("style").array()) ?? [] {
    guard let css = try? style.html() else { continue }
    let range = NSRange(css.startIndex..<css.endIndex, in: css)
    _ = try? style.html(regex.stringByReplacingMatches(in: css, range: range, withTemplate: "none"))
  }
}
