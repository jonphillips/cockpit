import Dependencies
import Foundation
import SQLiteData

/// The accessory bar. Each action calls the note, Find and teaching operations the Reader uses.
extension BrowserModel {
  public func addNoteTapped(_ page: BrowserPage) async {
    await perform {
      let capture = try await capture(page, readingDOM: false)
      sheet = .note(capture)
    }
  }

  public func keepFindTapped(_ page: BrowserPage) async {
    await perform {
      let capture = try await capture(page, readingDOM: true)
      // A Find needs a piece, so say now rather than after Jon has filled in the form.
      guard HTMLText.normalizedText(from: capture.html) != nil else { throw KeptPageOperations.Failure.unreadable }
      sheet = .find(capture)
    }
  }

  public func teachTapped(_ page: BrowserPage) async {
    await perform {
      let capture = try await capture(page, readingDOM: true)
      let artifactID = uuid(), noteID = uuid(), date = now
      let excludes = excludesPassageFromExport
      let pieceID = try await database.write { db in
        let pieceID = try KeptPageOperations.keep(
          url: capture.url, title: capture.title, html: capture.html, artifactID: artifactID, at: date, in: db)
        if let text = NoteText(passage: capture.passage, words: nil) {
          let source = try KeptPageOperations.noteSource(
            url: capture.url, title: capture.title, excludesPassageFromExport: excludes, in: db)
          try NoteOperations.add(text, source: source, id: noteID, at: date, in: db)
        }
        return pieceID
      }
      let reader = withDependencies(from: self) { ContentPieceReaderModel(contentPieceID: pieceID) }
      try await reader.$content.load()
      confirmation = Confirmation(message: "Page kept in your Library.")
      sheet = .teach(reader, passage: capture.passage)
    }
  }

  public func keepPageTapped(_ page: BrowserPage) async {
    await perform {
      let capture = try await capture(page, readingDOM: true)
      let artifactID = uuid(), date = now
      try await database.write { db in
        _ = try KeptPageOperations.keep(
          url: capture.url, title: capture.title, html: capture.html, artifactID: artifactID, at: date, in: db)
      }
      confirmation = Confirmation(message: "Page kept in your Library.")
    }
  }

  /// Saves a note with the page's title and address. It doesn't keep the page.
  public func saveNote(_ capture: PageCapture, words: String, linkURL: String? = nil) async -> Bool {
    guard let text = NoteText(passage: capture.passage, words: words) else { return false }
    return await perform {
      let id = uuid(), date = now
      let excludes = excludesPassageFromExport
      try await database.write { db in
        let source = try KeptPageOperations.noteSource(
          url: capture.url, title: capture.title, excludesPassageFromExport: excludes, in: db)
        try NoteOperations.add(text, source: source, linkURL: linkURL, id: id, at: date, in: db)
      }
      confirmation = Confirmation(message: "Note saved.")
    }
  }

  /// Captures the page, then keeps the Find, in one write.
  public func saveFind(_ capture: PageCapture, name: String, kind: String, linkURL: String? = nil) async -> Bool {
    await perform {
      let artifactID = uuid(), noteID = uuid(), date = now
      let excludes = excludesPassageFromExport
      let find = try await database.write { db in
        _ = try KeptPageOperations.capture(
          url: capture.url, title: capture.title, html: capture.html, artifactID: artifactID, at: date, in: db)
        let source = try KeptPageOperations.noteSource(
          url: capture.url, title: capture.title, excludesPassageFromExport: excludes, in: db)
        let id = try NoteOperations.keepFind(
          name: name, kind: kind, passage: capture.passage, source: source,
          linkURL: linkURL, noteID: noteID, at: date, in: db)
        return try PendingFind.find(id).fetchOne(db)
      }
      confirmation = Confirmation(message: "Kept as a Find.", findID: find?.state == .confirmed ? find?.id : nil,
        findKind: find?.kind, findName: find?.name, findPassage: capture.passage)
    }
  }

  public func sendToNewYorkList() async {
    guard let findID = confirmation?.findID else { return }
    await perform {
      try await newYorkListSender.send(findID, client: newYorkListClient, database: database)
      confirmation = Confirmation(message: "On your New York list.")
    }
  }

  private func capture(_ page: BrowserPage, readingDOM: Bool) async throws -> PageCapture {
    let url = page.url()
    guard let url, KeptPageOperations.isWebPage(url) else { throw KeptPageOperations.Failure.notAWebPage }
    let title = page.title()
    let selection = await page.selection()
    let html = readingDOM ? await page.dom() : nil
    guard page.url() == url else { throw PageChanged() }
    return PageCapture(id: uuid(), url: url, title: title, passage: selection.text.trimmedNonEmpty,
      links: selection.links, html: html)
  }

  /// One action at a time, so a repeated tap can't make a second note.
  @discardableResult
  private func perform(_ action: () async throws -> Void) async -> Bool {
    guard !isWorking else { return false }
    isWorking = true
    defer { isWorking = false }
    errorMessage = nil
    do {
      try await action()
      return true
    } catch {
      errorMessage = error.localizedDescription
      return false
    }
  }

  private struct PageChanged: LocalizedError {
    var errorDescription: String? { "The page changed while Cockpit was reading it. Try again." }
  }
}
