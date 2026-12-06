import Foundation

/// The source line shared by Process and Finds.
public enum ContentPieceSourceLabel {
  /// The Stream a piece is followed through: the first of its artifacts' Streams that is active.
  public static func followedStream(
    streamIDs: [Stream.ID], streamsByID: [Stream.ID: Stream]
  ) -> Stream? {
    streamIDs.lazy.compactMap { streamsByID[$0] }.first { $0.followState == .active }
  }

  public static func make(publisher: String, streamName: String?) -> String {
    if let streamName, !streamName.isEmpty { return streamName }
    return SenderDisplayName.make(from: publisher)
  }
}
