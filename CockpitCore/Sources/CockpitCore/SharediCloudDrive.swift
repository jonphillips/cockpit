import Foundation

public enum SharediCloudDrive {
  public static let rootPath =
    "Library/Mobile Documents/iCloud~com~jonphillips~platform/Documents"

  public static func rootURL(homeDirectory: URL) -> URL {
    homeDirectory.appending(path: rootPath, directoryHint: .isDirectory)
  }
}
