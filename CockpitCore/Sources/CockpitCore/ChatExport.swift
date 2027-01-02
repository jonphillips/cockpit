import Foundation

/// The versioned export the app writes and `CockpitMCP` reads (DECISIONS §47). It carries only what
/// the three read tools need: no IDs, mail bodies, senders, addresses, or paths.
public struct CockpitChatExport: Codable, Equatable, Sendable {
  public static let currentVersion = 1
  public static let containerIdentifier = "iCloud.com.jonphillips.cockpit"

  /// A withheld note carries only `words` and `date`.
  public struct Note: Codable, Equatable, Sendable {
    public var date: Date
    public var words: String?
    public var passage: String?
    public var sourceTitle: String?
    public var sourcePublisher: String?
    public var sourceURL: String?

    public init(
      date: Date, words: String? = nil, passage: String? = nil, sourceTitle: String? = nil,
      sourcePublisher: String? = nil, sourceURL: String? = nil
    ) {
      self.date = date
      self.words = words
      self.passage = passage
      self.sourceTitle = sourceTitle
      self.sourcePublisher = sourcePublisher
      self.sourceURL = sourceURL
    }
  }

  public struct Find: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable {
      case kept
      case onNewYorkList
    }

    public struct Details: Codable, Equatable, Sendable {
      public var status: Status
      public var descriptor: String?
      public var sourceTitle: String?
      public var sourcePublisher: String?
      public var sourceURL: String?

      public init(
        status: Status, descriptor: String? = nil, sourceTitle: String? = nil,
        sourcePublisher: String? = nil, sourceURL: String? = nil
      ) {
        self.status = status
        self.descriptor = descriptor
        self.sourceTitle = sourceTitle
        self.sourcePublisher = sourcePublisher
        self.sourceURL = sourceURL
      }
    }

    public var name: String
    public var kind: String
    /// Nil when only the name and kind may leave the device.
    public var details: Details?
    /// Set only for a Find Jon handed to a chat: the reference `stage_find_results` must answer with.
    public var reference: String?

    public init(name: String, kind: String, details: Details? = nil, reference: String? = nil) {
      self.name = name
      self.kind = kind
      self.details = details
      self.reference = reference
    }
  }

  public struct Claim: Codable, Equatable, Sendable {
    public var kind: String
    public var claim: String
    public var scope: String?
    public var date: Date

    public init(kind: String, claim: String, scope: String? = nil, date: Date) {
      self.kind = kind
      self.claim = claim
      self.scope = scope
      self.date = date
    }
  }

  public enum DecodeError: Error, Equatable {
    case unsupportedVersion(Int)
  }

  public var version: Int
  public var generatedAt: Date
  public var device: String
  public var notes: [Note]
  public var finds: [Find]
  public var knowledge: [Claim]

  public init(
    version: Int = Self.currentVersion, generatedAt: Date, device: String,
    notes: [Note] = [], finds: [Find] = [], knowledge: [Claim] = []
  ) {
    self.version = version
    self.generatedAt = generatedAt
    self.device = device
    self.notes = notes
    self.finds = finds
    self.knowledge = knowledge
  }

  public func encoded() throws -> Data {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(self)
  }

  /// The version is read first, so a newer shape fails as a version mismatch rather than a bad file.
  public static func decode(_ data: Data) throws -> Self {
    struct Header: Decodable { var version: Int }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let version = try decoder.decode(Header.self, from: data).version
    guard version == currentVersion else { throw DecodeError.unsupportedVersion(version) }
    return try decoder.decode(Self.self, from: data)
  }
}
