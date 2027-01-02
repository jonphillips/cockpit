@testable import CockpitCore
import Testing

struct FindSearchTests {
  @Test("The search is the name, with the kind for a book or recipe, and a plus survives")
  func url() {
    #expect(FindSearch.url(name: "How  Long Gone", kind: "other")?.absoluteString
      == "https://www.google.com/search?q=How%20Long%20Gone")
    #expect(FindSearch.url(name: "Little Gestures", kind: "book")?.absoluteString
      == "https://www.google.com/search?q=Little%20Gestures%20book")
    #expect(FindSearch.url(name: "The Soup Book", kind: "Book")?.absoluteString
      == "https://www.google.com/search?q=The%20Soup%20Book")
    #expect(FindSearch.url(name: "Disney+ & more", kind: "product")?.absoluteString
      == "https://www.google.com/search?q=Disney%2B%20%26%20more")
    #expect(FindSearch.url(name: "  ", kind: "other") == nil)
  }
}
