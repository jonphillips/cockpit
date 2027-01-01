import Foundation

/// What the Reader needs to turn a kept page's capture into an article.
public struct KeptPageSource: Equatable, Sendable {
  public let html: String
  public let address: URL?
  public let title: String
  public let heldText: String?

  /// Nil when the capture holds no article, or when this device holds fuller text from somewhere else, such as
  /// a Stream's whole story against a signed-out preview.
  func readerDocument() -> String? {
    guard let article = KeptPageArticle.extract(html: html, address: address, title: title) else { return nil }
    if let heldText, heldText.count > article.text.count, heldText != HTMLText.normalizedText(from: html) {
      return nil
    }
    return KeptPageArticle.readerDocument(article)
  }
}

public enum KeptPageBody: Equatable, Sendable {
  case none
  case preparing
  case article(html: String)
}

extension ContentPieceReaderModel {
  public var keptPageBody: KeptPageBody {
    guard let source = row?.keptPage else { return .none }
    guard let preparedKeptPage, preparedKeptPage.source == source else { return .preparing }
    return preparedKeptPage.document.map { .article(html: $0) } ?? .none
  }

  /// Reads the article out of the capture, off the main actor: a page can be megabytes of markup.
  public func prepareKeptPage() async {
    guard let source = row?.keptPage, preparedKeptPage?.source != source else { return }
    let document = await Task.detached(priority: .userInitiated) { source.readerDocument() }.value
    guard !Task.isCancelled else { return }
    preparedKeptPage = PreparedKeptPage(source: source, document: document)
  }
}

struct PreparedKeptPage: Equatable, Sendable {
  let source: KeptPageSource
  let document: String?
}
