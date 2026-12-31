import Foundation

extension ContentPieceReaderModel {
  /// Resolves the local Artifact provenance once for the Reader. Artifacts are device-local, so a
  /// message link, like the message's web address, is available only on the device that ingested it.
  public func loadMailMessageLink() async {
    guard isGmailSource else {
      mailMessageURL = nil
      webVersionURL = nil
      return
    }
    do {
      let provenance = try await database.read { db in
        try GmailArtifactProvenance.latest(forContentPiece: contentPieceID, in: db)
      }
      mailMessageURL = MailMessageLink.url(rfcMessageID: provenance?.rfcMessageID)
      webVersionURL = provenance?.webVersionURL
    } catch is CancellationError {
    } catch {
      mailMessageURL = nil
      webVersionURL = nil
    }
  }
}
