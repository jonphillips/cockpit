import Foundation
import SQLiteData

/// What this device's rows show about where each note and Find came from.
struct ChatExportEvidence {
  let pieces: [ContentPiece.ID: ContentPiece]
  private let gmailPieceIDs: Set<ContentPiece.ID>
  private let acquiredPieceIDs: Set<ContentPiece.ID>
  private let notesByFindID: [PendingFind.ID: [Note]]
  /// Pieces with any note that withholds its passage, linked or made on the same web address.
  private let withheldPieceIDs: Set<ContentPiece.ID>

  init(notes: [Note], finds: [PendingFind], in db: Database) throws {
    let ids = Array(Set(finds.map(\.contentPieceID) + notes.compactMap(\.contentPieceID)))
    pieces = Dictionary(
      try ContentPiece.where { $0.id.in(ids) }.fetchAll(db).map { ($0.id, $0) },
      uniquingKeysWith: { first, _ in first })
    gmailPieceIDs = Set(
      try Artifact.where { $0.transport.eq(StreamTransport.gmail) }
        .select(\.contentPieceID).fetchAll(db).compactMap { $0 })
    acquiredPieceIDs = try Artifact.acquiredContentPieceIDs(in: db)
    notesByFindID = Dictionary(grouping: notes.filter { $0.findID != nil }, by: { $0.findID! })
    var withheld: Set<ContentPiece.ID> = []
    for note in notes where note.excludesPassageFromExport {
      if let id = note.contentPieceID { withheld.insert(id) }
      if let url = note.sourceURL.flatMap({ URL(string: $0) }), KeptPageOperations.isWebPage(url) {
        withheld.insert(KeptPageOperations.pieceID(for: url))
      }
    }
    withheldPieceIDs = withheld
  }

  func isMail(_ piece: ContentPiece) -> Bool {
    piece.kind == .email || gmailPieceIDs.contains(piece.id)
  }

  func isPrivateMail(_ piece: ContentPiece) -> Bool {
    isMail(piece) && EmailTreatment.withholdsPassage(piece.emailTreatment)
  }

  /// Whether more than a Find's name and kind may leave the device.
  func allowsDetails(of find: PendingFind, on piece: ContentPiece) -> Bool {
    let notes = notesByFindID[find.id] ?? []
    guard !isPrivateMail(piece), !withheldPieceIDs.contains(piece.id),
      !notes.contains(where: \.excludesPassageFromExport)
    else { return false }
    // No Stream delivered it here, so it may be a page kept in a browser opened from private mail.
    // Only a note on the Find records that it wasn't.
    return isMail(piece) || acquiredPieceIDs.contains(piece.id) || !notes.isEmpty
  }
}
