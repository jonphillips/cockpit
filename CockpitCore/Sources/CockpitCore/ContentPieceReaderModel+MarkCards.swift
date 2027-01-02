import CoreGraphics
import Foundation
import SQLiteData

/// The card beside a tapped mark, and where it points on the page (in points from the web view's corner).
public struct MarkCard: Equatable, Identifiable, Sendable {
  public let markID: ArticleMark.ID
  public let rect: CGRect
  /// The address of the link Jon tapped, when the tap was on one.
  public var link: URL?
  public var id: ArticleMark.ID { markID }
}

/// Which mark the previous/next bar moved to. The serial lets the same mark be scrolled to twice.
public struct MarkFocus: Equatable, Sendable {
  public let index: Int
  public let serial: Int
}

extension ContentPieceReaderModel {
  public var cardMark: ArticleMark? {
    markCard.flatMap { card in marks.first { $0.id == card.markID } }
  }

  public var hasSkippedMarks: Bool { marks.contains { $0.decision == .skipped } }

  /// "41 marked · 6 wanted". A skipped mark is no longer marked.
  public var markBarText: String? {
    guard showsMarks, !marks.isEmpty else { return nil }
    let marked = marks.filter { $0.decision != .skipped }.count
    let wanted = marks.filter { $0.decision == .wanted }.count
    return wanted == 0 ? "\(marked) marked" : "\(marked) marked · \(wanted) wanted"
  }

  /// A tap on a painted mark, by its place in the painted list. Link taps and plain taps both report here, so the
  /// same mark twice is one card. A link's tap keeps its address, whichever of the two reports first.
  public func markTapped(index: Int, rect: CGRect, link: URL? = nil) {
    let painted = paintedMarks
    guard painted.indices.contains(index) else { return }
    let id = painted[index].id
    guard link != nil || markCard?.markID != id else { return }
    markCard = MarkCard(markID: id, rect: rect, link: link)
  }

  public func closeMarkCard() { markCard = nil }

  /// Want or Skip, from the card. Either closes it and the page paints again.
  public func decideMark(_ choice: MarkChoice, id: ArticleMark.ID) async {
    do {
      try await database.write { db in try ArticleMarkOperations.decide(choice, markID: id, in: db) }
      markCard = nil
      await loadMarkUp()
    } catch is CancellationError {
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  /// Moves to the next or previous mark that shows on the page, wrapping at the ends.
  public func stepMark(_ step: Int) {
    let shown = paintedMarks.enumerated()
      .filter { showsSkippedMarks || $0.element.decision != .skipped }
      .map(\.offset)
    let current = markFocus?.index
    let next = step > 0
      ? shown.first { index in current.map { index > $0 } ?? true } ?? shown.first
      : shown.last { index in current.map { index < $0 } ?? true } ?? shown.last
    guard let next else { return }
    markFocus = MarkFocus(index: next, serial: (markFocus?.serial ?? 0) + 1)
  }

  public var hasWantedMarks: Bool { marks.contains { $0.decision == .wanted } }

  /// Hand Off in the mark bar: the wanted marks' Finds, as text for a chat.
  public func handOffWanted() async {
    let pieceID = contentPieceID
    let date = now
    do {
      let handoff = try await database.write { db in
        let ids = try FindChatOperations.wantedFindIDs(pieceID: pieceID, in: db)
        return try FindChatOperations.handOff(ids, at: date, in: db)
      }
      chatShare = FindChatShare(text: handoff.text, count: handoff.references.count)
    } catch is CancellationError {
    } catch {
      errorMessage = error.localizedDescription
    }
  }
}
