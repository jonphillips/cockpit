import Foundation

/// A web search for a thing's name, which is what Jon does next with most Finds.
public enum FindSearch {
  public static func url(name: String, kind: String) -> URL? {
    var query = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    guard !query.isEmpty else { return nil }
    // A title alone finds the film; the kind says which one is meant.
    let kind = kind.lowercased()
    if ["book", "recipe"].contains(kind), !query.lowercased().contains(kind) { query += " " + kind }
    var components = URLComponents(string: "https://www.google.com/search")
    components?.queryItems = [URLQueryItem(name: "q", value: query)]
    // A bare + would be read as a space.
    let encoded = components?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
    components?.percentEncodedQuery = encoded
    return components?.url
  }
}
