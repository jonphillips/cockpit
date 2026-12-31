import CockpitCore

/// An item whose long text is excerpted, so that any one of them fits in an answer.
protocol Clippable: Encodable, Equatable, Sendable {
  func clipped() -> Self
}

/// Four fields this long still fit under an answer's byte budget, whatever the characters.
private let maxFieldCharacters = 5_000

private func clip(_ value: String) -> String {
  value.count > maxFieldCharacters ? String(value.prefix(maxFieldCharacters)) + "…" : value
}

extension CockpitChatExport.Note: Clippable {
  func clipped() -> Self {
    var note = self
    note.words = words.map(clip)
    note.passage = passage.map(clip)
    note.sourceTitle = sourceTitle.map(clip)
    note.sourceURL = sourceURL.map(clip)
    return note
  }
}

extension CockpitChatExport.Find: Clippable {
  func clipped() -> Self {
    var find = self
    find.name = clip(name)
    find.details?.descriptor = details?.descriptor.map(clip)
    find.details?.sourceTitle = details?.sourceTitle.map(clip)
    find.details?.sourceURL = details?.sourceURL.map(clip)
    return find
  }
}

extension CockpitChatExport.Claim: Clippable {
  func clipped() -> Self {
    var claim = self
    claim.claim = clip(self.claim)
    claim.scope = scope.map(clip)
    return claim
  }
}
