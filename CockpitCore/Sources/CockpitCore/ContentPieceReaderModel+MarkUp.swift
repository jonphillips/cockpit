import Foundation
import LLMClientKit
import Dependencies
import SQLiteData

extension ContentPieceReaderModel {
  /// Mark Up is offered for a piece whose Reader body is HTML, never for personal, transactional or
  /// unclassified mail (`EmailTreatment.withholdsPassage`; DECISIONS §50).
  public var offersMarkUp: Bool {
    guard let row, case .html = bodyPresentation else { return false }
    if row.kind == .email { return !EmailTreatment.withholdsPassage(row.emailTreatment) }
    return row.keptPage != nil
  }

  public var hasMarks: Bool { markUpRun != nil }
  public var isMarkingUp: Bool { markUpRun?.isRunning == true }
  public var showsMarks: Bool { markUpRun?.isShown == true }

  /// What the page should paint: each shown mark's quotes, in article order.
  public var markQuotes: [String] {
    guard showsMarks else { return [] }
    return marks.filter { $0.decision != .skipped }.sorted { $0.position < $1.position }.flatMap(\.quotes)
  }

  /// "41 marked · 9¢", or what is still happening.
  public var markUpNotice: String? {
    guard let run = markUpRun else { return nil }
    if run.isRunning { return "Marking up… \(run.partsDone + run.partsFailed) of \(run.partsTotal) parts" }
    let count = marks.count
    var text = count == 0 ? "Nothing to mark · \(Self.costText(run.cost))" : "\(count) marked · \(Self.costText(run.cost))"
    if run.wasCut { text += " · Only the first \(MarkUpArticle.characterLimit.formatted()) characters were marked" }
    return text
  }

  static func costText(_ dollars: Double) -> String {
    let cents = Int((dollars * 100).rounded())
    return cents < 1 ? "<1¢" : "\(cents)¢"
  }

  public func loadMarkUp() async {
    let id = contentPieceID
    do {
      let (run, marks) = try await database.read { db in
        (try ArticleMarkUp.find(id).fetchOne(db),
          try ArticleMark.where { $0.contentPieceID.eq(id) }.order(by: \.position).fetchAll(db))
      }
      markUpRun = run
      self.marks = marks
    } catch is CancellationError {
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  /// One tap on one article: a paid call through `ModelClient`, never the on-device model.
  public func markUp() async {
    guard offersMarkUp, !isMarkingUp, let row, case let .html(rawHTML) = bodyPresentation else { return }
    guard hasMarkUpKey else { return }
    errorMessage = nil
    markUpFailureMessage = nil
    let article = MarkUpArticle(html: rawHTML)
    let (parts, wasCut) = article.parts()
    let id = row.id, date = now, model = JudgmentModel.displayName
    do {
      try await database.write { db in
        try ArticleMarkOperations.begin(
          pieceID: id, partsTotal: parts.count, wasCut: wasCut, model: model, at: date, in: db)
      }
    } catch {
      errorMessage = error.localizedDescription
      return
    }
    markUpParts = parts
    markUpLinks = article.links
    failedMarkUpParts = []
    await loadMarkUp()
    runMarkUp(parts: parts, title: row.title, publisher: markUpPublisher)
  }

  private var hasMarkUpKey: Bool {
    guard apiKeyStore.key(.anthropic) != nil else {
      errorMessage = "Add an Anthropic key in Settings to use Mark Up."
      return false
    }
    return true
  }

  /// Bare sender addresses are never sent as a publisher name.
  private var markUpPublisher: String {
    let name = row?.publisherName ?? ""
    return name.contains("@") ? "" : name
  }

  /// Mark Up Again: replaces undecided marks and keeps decided ones.
  public func markUpAgain() async { await markUp() }

  public func retryFailedMarkUpParts() async {
    guard let row, offersMarkUp, !isMarkingUp, !failedMarkUpParts.isEmpty, hasMarkUpKey else { return }
    let parts = failedMarkUpParts
    let id = row.id
    failedMarkUpParts = []
    markUpFailureMessage = nil
    do {
      try await database.write { db in
        for _ in parts { try ArticleMarkOperations.retryStarted(pieceID: id, in: db) }
      }
    } catch {
      errorMessage = error.localizedDescription
      return
    }
    await loadMarkUp()
    runMarkUp(parts: parts, title: row.title, publisher: markUpPublisher)
  }

  public func setMarksShown(_ isShown: Bool) async {
    let id = contentPieceID
    do {
      try await database.write { db in try ArticleMarkOperations.setShown(isShown, pieceID: id, in: db) }
      await loadMarkUp()
    } catch is CancellationError {
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  /// Leaving the piece keeps what arrived: parts save as they finish, and the task is not cancelled.
  private func runMarkUp(parts: [MarkUpPart], title: String, publisher: String) {
    let engine = MarkUpEngine(modelClient: markUpModelClient)
    let links = markUpLinks, id = contentPieceID, database = database
    let allParts = markUpParts
    markUpTask = Task { [self] in
      await engine.run(parts: parts, linkCount: links.count, title: title, publisher: publisher) { result in
        try? await database.write { db in
          try ArticleMarkOperations.save(result, links: links, pieceID: id, in: db)
        }
        await self.partFinished(result, of: allParts)
      }
    }
  }

  private func partFinished(_ result: MarkUpPartResult, of parts: [MarkUpPart]) async {
    if let failure = result.failure, let part = parts.first(where: { $0.index == result.partIndex }) {
      failedMarkUpParts.append(part)
      markUpFailureMessage = "Part \(part.index + 1) failed: \(failure)"
    }
    await loadMarkUp()
  }
}

/// The model Mark Up calls: Cockpit's judgment model, never the package default (JUDGMENT-CONTRACT § 9).
private enum MarkUpModelClientKey: DependencyKey {
  static var liveValue: any ModelClient { JudgmentModel.makeClient() }
  static var testValue: any ModelClient { JudgmentModel.makeClient() }
}

extension DependencyValues {
  public var markUpModelClient: any ModelClient {
    get { self[MarkUpModelClientKey.self] }
    set { self[MarkUpModelClientKey.self] = newValue }
  }
}
