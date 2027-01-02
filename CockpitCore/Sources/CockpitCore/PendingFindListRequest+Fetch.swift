import Foundation
import SQLiteData

extension PendingFindListRequest {
  public func fetch(_ db: Database) throws -> Value {
    let artifacts = try ArtifactScreenRead.fetchAll(db)
    let todayOfferIDs = Set(try TodayRequest().fetch(db, artifacts: artifacts).rows.compactMap { row in
      OfferPieces.isOffer(role: row.role, treatment: row.treatment) ? row.id : nil
    })
    let routing = try CurationRouting.snapshot(in: db, artifacts: artifacts)
    let selections = try PendingFind
      .join(ContentPiece.all) { $0.contentPieceID.eq($1.id) }
      .select {
        SelectedFind.Columns(
          id: $0.id, contentPieceID: $0.contentPieceID, title: $1.title, publisher: $1.publisher,
          kind: $0.kind, name: $0.name, descriptor: $0.descriptor, rationale: $0.rationale,
          state: $0.state, sourceURL: $0.sourceURL,
          publishedAt: $1.publishedAt, createdAt: $1.createdAt, emailTreatment: $1.emailTreatment,
          pageURL: $1.canonicalURL)
      }
      .fetchAll(db)
    let pieceIDs = Set(selections.map(\.contentPieceID))
    let artifactsByPiece = Dictionary(grouping: artifacts, by: \.contentPieceID)
    let allNotes = try Note.all.fetchAll(db)
    let notesByFind = Dictionary(grouping: allNotes, by: \.findID)
    let notesByPiece = Dictionary(grouping: allNotes.flatMap { note in
      note.sourcePieceIDs.map { ($0, note) }
    }, by: \.0).mapValues { $0.map(\.1) }
    var streamIDs: [ContentPiece.ID: [Stream.ID]] = [:]
    for artifact in artifacts {
      guard let pieceID = artifact.contentPieceID, pieceIDs.contains(pieceID), let streamID = artifact.streamID else {
        continue
      }
      streamIDs[pieceID, default: []].append(streamID)
    }
    let streams = Dictionary(uniqueKeysWithValues: try Stream.all.fetchAll(db).map { ($0.id, $0) })
    var value = Value()
    value.rows = selections.map { selection in
      makeRow(selection, artifacts: artifactsByPiece[selection.contentPieceID] ?? [], notesByFind: notesByFind, notesByPiece: notesByPiece,
        streamIDs: streamIDs, streams: streams, routing: routing, todayOfferIDs: todayOfferIDs)
    }
    value.rows = value.rows.filter { showDismissed || $0.section != .dismissed }.sorted(by: rowOrder)
    let finds = Dictionary(uniqueKeysWithValues: selections.map { ($0.id, $0) })
    value.chatAnswers = try FindChatAnswer.all.fetchAll(db).compactMap { answer in
      finds[answer.findID].map { find in
        ChatAnswer(
          findID: answer.findID, findName: find.name, kind: find.kind, how: answer.how, shop: answer.shop,
          address: answer.address, url: answer.url, price: answer.price, stagedAt: answer.stagedAt)
      }
    }.sorted { ($0.stagedAt, $0.findID.uuidString) > ($1.stagedAt, $1.findID.uuidString) }
    return value
  }

  private func makeRow(
    _ selection: SelectedFind, artifacts: [ArtifactScreenRead], notesByFind: [PendingFind.ID?: [Note]],
    notesByPiece: [ContentPiece.ID: [Note]], streamIDs: [ContentPiece.ID: [Stream.ID]],
    streams: [Stream.ID: Stream], routing: CurationRoutingSnapshot, todayOfferIDs: Set<ContentPiece.ID>
  ) -> Row {
    let findNotes = (notesByFind[selection.id] ?? []).sorted { $0.createdAt < $1.createdAt }
    let findNote = findNotes.first { $0.linkURL != nil && $0.linkURL == selection.sourceURL }
      ?? findNotes.first { $0.linkURL != nil } ?? findNotes.first
    let pieceNotes = notesByPiece[selection.contentPieceID] ?? []
    let isPrivate = artifacts.allSatisfy { $0.transport == .web }
      && (pieceNotes.isEmpty || pieceNotes.contains(where: \.excludesPassageFromExport))
    return Row(
      selection: selection,
      sourceLabel: ContentPieceSourceLabel.make(
        publisher: selection.publisher,
        streamName: ContentPieceSourceLabel.followedStream(
          streamIDs: streamIDs[selection.contentPieceID] ?? [], streamsByID: streams)?.name),
      isOffer: OfferPieces.isOffer(role: routing.role(for: selection.contentPieceID), treatment: selection.emailTreatment),
      isOnToday: todayOfferIDs.contains(selection.contentPieceID),
      passage: findNote?.passage, linkURL: findNote?.linkURL,
      isWebCaptureOnly: artifacts.allSatisfy { $0.transport == .web },
      mayBePrivatePage: isPrivate)
  }

  private func rowOrder(_ lhs: Row, _ rhs: Row) -> Bool {
    if lhs.sortDate != rhs.sortDate { return lhs.sortDate > rhs.sortDate }
    let nameOrder = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
    if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
    return lhs.id.uuidString < rhs.id.uuidString
  }
}
