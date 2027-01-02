import Dependencies
import Foundation
import LLMClientKit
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
  public var isMarkingUp: Bool { markUpRuns.running.contains(contentPieceID) }
  public var markUpRevision: Int { markUpRuns.revision }
  public var showsMarks: Bool { markUpRun?.isShown == true }
  /// Some parts never finished, and nothing is working on them.
  public var canFinishMarkUp: Bool { !isMarkingUp && markUpRun?.isFinished == false }

  /// What the page searches for, in article order. Skipped marks stay in the search, hidden unless Jon asked to
  /// see them, so skipping one never moves another's highlight, and a tap's index names the same mark.
  public var paintedMarks: [ArticleMark] {
    guard showsMarks else { return [] }
    return marks.sorted { $0.position < $1.position }
  }

  public var markQuotes: [[String]] { paintedMarks.map(\.quotes) }
  public var markDecisions: [String] {
    paintedMarks.map { $0.decision == .skipped && !showsSkippedMarks ? "hidden" : $0.decision.rawValue }
  }

  /// "41 marked · 9¢", or what is still happening.
  public var markUpNotice: String? {
    guard let run = markUpRun else { return nil }
    if isMarkingUp { return "Marking up… \(run.finishedParts.count) of \(run.partsTotal) parts" }
    let cost = Self.costText(run.cost)
    var text = marks.isEmpty && run.isFinished ? "Nothing to mark · \(cost)" : "\(marks.count) marked · \(cost)"
    if run.wasCut { text += " · Only the first \(MarkUpArticle.characterLimit.formatted()) characters were marked" }
    return text
  }

  public var markUpUnfinishedMessage: String? {
    guard canFinishMarkUp, let run = markUpRun else { return nil }
    let left = run.partsTotal - run.finishedParts.count
    let parts = left == 1 ? "1 part wasn't marked." : "\(left) parts weren't marked."
    return run.failure.map { "\(parts) \($0)" } ?? parts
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
      if markUpRun != run { markUpRun = run }
      if self.marks != marks { self.marks = marks }
    } catch is CancellationError {
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  /// One tap on one article: a paid call through `ModelClient`, never the on-device model. Marking up again
  /// replaces undecided marks and keeps decided ones.
  public func markUp() async {
    guard let article = markUpArticle() else { return }
    let (parts, wasCut) = article.parts()
    let id = contentPieceID, date = now, model = JudgmentModel.displayName
    await startMarkUp(article, parts: parts) { db in
      try ArticleMarkOperations.begin(
        pieceID: id, partsTotal: parts.count, wasCut: wasCut, sourceKey: article.key, model: model, at: date, in: db)
    }
  }

  /// Marks only the parts that never finished. When the article has changed since, its parts have too, so the
  /// whole article is marked again.
  public func finishMarkUp() async {
    guard canFinishMarkUp, let run = markUpRun, let article = markUpArticle() else { return }
    guard run.sourceKey == article.key else { return await markUp() }
    let id = contentPieceID
    let parts = article.parts().parts.filter { !run.finishedParts.contains($0.index) }
    await startMarkUp(article, parts: parts) { db in
      try ArticleMarkUp.find(id).update { $0.failure = #bind(nil) }.execute(db)
    }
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

  /// The article to send, or nil when it can't be: not offered, already running, or no key.
  private func markUpArticle() -> MarkUpArticle? {
    guard offersMarkUp, !isMarkingUp, case let .html(rawHTML) = bodyPresentation else { return nil }
    guard apiKeyStore.key(.anthropic) != nil else {
      errorMessage = "Add an Anthropic key in Settings to use Mark Up."
      return nil
    }
    return MarkUpArticle(html: rawHTML)
  }

  /// Bare sender addresses are never sent as a publisher name.
  private var markUpPublisher: String {
    let name = row?.publisherName ?? ""
    return name.contains("@") ? "" : name
  }

  private func startMarkUp(
    _ article: MarkUpArticle, parts: [MarkUpPart], prepare: @escaping @Sendable (Database) throws -> Void
  ) async {
    errorMessage = nil
    do {
      try await database.write { db in try prepare(db) }
    } catch {
      errorMessage = error.localizedDescription
      return
    }
    let engine = MarkUpEngine(modelClient: markUpModelClient)
    let id = contentPieceID, database = database, runs = markUpRuns
    let title = row?.title ?? "", publisher = markUpPublisher
    runs.start(id) {
      await engine.run(parts: parts, linkCount: article.links.count, title: title, publisher: publisher) { result in
        // Each part saves as it finishes, so leaving the piece or losing the app keeps what arrived.
        try? await database.write { db in
          try ArticleMarkOperations.save(result, links: article.links, pieceID: id, in: db)
        }
        await runs.saved()
      }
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
