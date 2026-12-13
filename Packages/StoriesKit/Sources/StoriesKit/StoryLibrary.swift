import Foundation

/// The stories bundled with the app: every `stories/*.md` resource of this package,
/// parsed with `StoryParser`. Newest `date` first, then by id. A file that fails to
/// parse is left out (the bundled-story test catches that before it ships).
public enum StoryLibrary {
  public static let stories: [Story] = loadBundled()

  static func loadBundled(bundle: Bundle = .module) -> [Story] {
    let urls = bundle.urls(forResourcesWithExtension: "md", subdirectory: "stories") ?? []
    return urls.compactMap { url in
      guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
      return try? StoryParser.parse(text)
    }
    .sorted {
      switch ($0.date, $1.date) {
      case let (a?, b?) where a != b: return a > b
      case (_?, nil): return true
      case (nil, _?): return false
      default: return $0.id < $1.id
      }
    }
  }
}
