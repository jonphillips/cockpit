import Foundation

/// The source line shared by Process and Finds.
public enum ContentPieceSourceLabel {
  public static func make(
    publisher: String,
    contentPieceID: ContentPiece.ID,
    artifactsByContentPieceID: [ContentPiece.ID: [Artifact]],
    streamsByID: [Stream.ID: Stream]
  ) -> String {
    let streamName = (artifactsByContentPieceID[contentPieceID] ?? [])
      .compactMap { artifact in artifact.streamID.flatMap { streamsByID[$0] } }
      .first(where: { $0.followState == .active })?.name
    return make(publisher: publisher, streamName: streamName)
  }

  public static func make(publisher: String, streamName: String?) -> String {
    if let streamName, !streamName.isEmpty { return streamName }
    return SenderDisplayName.make(from: publisher)
  }
}
