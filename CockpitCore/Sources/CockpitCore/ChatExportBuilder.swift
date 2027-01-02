import Foundation
import SQLiteData

/// Builds the chat export. Each rule errs toward leaving out: when the rows can't show that
/// something is safe to share, it isn't shared (M7 · S-n6).
public enum ChatExportBuilder {
  public static func build(in db: Database, generatedAt: Date, device: String) throws -> CockpitChatExport {
    let notes = try Note.fetchAll(db)
    let finds = try PendingFind.fetchAll(db).filter { $0.state == .confirmed || $0.state == .onErrandList }
    let evidence = try ChatExportEvidence(notes: notes, finds: finds, in: db)
    let references = Dictionary(
      try FindChatHandoff.all.fetchAll(db).map { ($0.findID, $0.reference) }, uniquingKeysWith: { first, _ in first })
    return CockpitChatExport(
      generatedAt: generatedAt,
      device: device,
      notes: notes
        .sorted { ($0.createdAt, $0.id.uuidString) > ($1.createdAt, $1.id.uuidString) }
        .compactMap { exported($0, evidence: evidence) },
      finds: finds
        .sorted { ($0.name.lowercased(), $0.id.uuidString) < ($1.name.lowercased(), $1.id.uuidString) }
        .map { exported($0, evidence: evidence, reference: references[$0.id]) },
      knowledge: try currentClaims(in: db))
  }

  private static func exported(_ note: Note, evidence: ChatExportEvidence) -> CockpitChatExport.Note? {
    let piece = note.contentPieceID.flatMap { evidence.pieces[$0] }
    let isMail = piece.map(evidence.isMail) ?? false
    if note.excludesPassageFromExport || piece.map(evidence.isPrivateMail) == true {
      guard let words = ChatExportText.scrubbed(note.words) else { return nil }
      return .init(date: note.createdAt, words: words)
    }
    // A mail note's publisher is its sender. Only a held non-mail piece, or a web address, shows
    // that this one isn't.
    let isWeb = KeptPageOperations.isWebPage(note.sourceURL.flatMap { URL(string: $0) })
    let namesPublication = !isMail && (piece != nil || isWeb)
    return .init(
      date: note.createdAt,
      words: ChatExportText.scrubbed(note.words),
      passage: ChatExportText.scrubbed(note.passage),
      sourceTitle: ChatExportText.scrubbed(note.sourceTitle),
      sourcePublisher: namesPublication ? ChatExportText.publisher(note.sourcePublisher) : nil,
      sourceURL: isMail ? nil : ChatExportText.webURL(note.sourceURL))
  }

  private static func exported(
    _ find: PendingFind, evidence: ChatExportEvidence, reference: String?
  ) -> CockpitChatExport.Find {
    var value = CockpitChatExport.Find(
      name: ChatExportText.scrubbed(find.name) ?? "", kind: ChatExportText.scrubbed(find.kind) ?? "",
      reference: reference)
    guard let piece = evidence.pieces[find.contentPieceID], evidence.allowsDetails(of: find, on: piece)
    else { return value }
    let isMail = evidence.isMail(piece)
    value.details = .init(
      status: find.state == .onErrandList ? .onNewYorkList : .kept,
      descriptor: ChatExportText.scrubbed(find.descriptor),
      sourceTitle: ChatExportText.scrubbed(piece.title),
      sourcePublisher: isMail ? nil : ChatExportText.publisher(piece.publisher),
      // A link taken from mail can name its recipient in its path.
      sourceURL: isMail ? nil : ChatExportText.webURL(find.sourceURL ?? piece.canonicalURL))
    return value
  }

  private static func currentClaims(in db: Database) throws -> [CockpitChatExport.Claim] {
    let claims = try PersonalKnowledgeClaim.fetchAll(db)
    // A correction can arrive by sync before the claim it replaces is marked.
    let corrected = Set(claims.compactMap(\.correctsID))
    return claims
      .filter { $0.status == .current && $0.supersededByID == nil && !corrected.contains($0.id) }
      .sorted { ($0.kind.rawValue, $0.createdAt, $0.id.uuidString) < ($1.kind.rawValue, $1.createdAt, $1.id.uuidString) }
      .map {
        .init(
          kind: $0.kind.rawValue, claim: ChatExportText.scrubbed($0.claim) ?? "",
          scope: ChatExportText.scrubbed($0.scope), date: $0.createdAt)
      }
  }
}
