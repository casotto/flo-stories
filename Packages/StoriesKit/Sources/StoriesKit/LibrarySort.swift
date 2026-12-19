// How the Library orders albums. Navidrome sends `playDate` (last time *you* played
// anything from the album, per user) and `createdAt` (when the album first appeared in
// the library, i.e. when it was uploaded/scanned) as ISO 8601 strings.
import Foundation

public enum LibraryAlbumOrder: String, CaseIterable, Identifiable, Sendable {
  case lastPlayed
  case recentlyAdded
  case name

  public var id: String { rawValue }

  public var title: String {
    switch self {
    case .lastPlayed: return "Last played"
    case .recentlyAdded: return "Recently added"
    case .name: return "Name"
    }
  }

  /// The default when nothing is stored.
  public static let `default`: LibraryAlbumOrder = .lastPlayed

  public init(stored: String?) {
    self = stored.flatMap(LibraryAlbumOrder.init(rawValue:)) ?? .default
  }
}

/// What the sort needs to know about one album.
public struct LibrarySortKey: Sendable {
  public var name: String
  public var playDate: String
  public var createdAt: String

  public init(name: String, playDate: String = "", createdAt: String = "") {
    self.name = name
    self.playDate = playDate
    self.createdAt = createdAt
  }
}

public enum LibrarySort {
  /// Sorts `items` for the Library.
  /// - `lastPlayed`: most recently played first; albums never played follow, newest
  ///   uploads first (so a fresh download is easy to find before you've played it).
  /// - `recentlyAdded`: newest `createdAt` first; missing dates go last.
  /// - `name`: case- and diacritic-insensitive A→Z.
  /// Ties always fall back to name, so the order is stable between refreshes.
  public static func sorted<T>(
    _ items: [T], by order: LibraryAlbumOrder, key: (T) -> LibrarySortKey
  ) -> [T] {
    // Parse each date once, not once per comparison.
    let decorated = items.map { item -> (T, String, Date?, Date?) in
      let k = key(item)
      return (item, k.name, parseDate(k.playDate), parseDate(k.createdAt))
    }
    let byName: (String, String) -> Bool = {
      $0.compare($1, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedAscending
    }
    // Newest first; nil after any date; equal → nil (caller falls back).
    func newer(_ a: Date?, _ b: Date?) -> Bool? {
      switch (a, b) {
      case let (a?, b?): return a == b ? nil : a > b
      case (.some, nil): return true
      case (nil, .some): return false
      case (nil, nil): return nil
      }
    }
    let result: [(T, String, Date?, Date?)]
    switch order {
    case .name:
      result = decorated.sorted { byName($0.1, $1.1) }
    case .recentlyAdded:
      result = decorated.sorted { newer($0.3, $1.3) ?? byName($0.1, $1.1) }
    case .lastPlayed:
      result = decorated.sorted {
        newer($0.2, $1.2) ?? newer($0.3, $1.3) ?? byName($0.1, $1.1)
      }
    }
    return result.map(\.0)
  }

  /// Navidrome dates: `2026-12-18T09:15:02.123456789Z`, `2026-12-18T09:15:02Z`,
  /// `2026-12-18T09:15:02.12+01:00`. Empty or the Go zero time (`0001-01-01…`) → nil.
  public static func parseDate(_ raw: String) -> Date? {
    let s = raw.trimmingCharacters(in: .whitespaces)
    guard !s.isEmpty, !s.hasPrefix("0001-") else { return nil }
    // ISO8601DateFormatter accepts at most milliseconds, so cut longer fractions.
    var trimmed = s
    if let dot = s.firstIndex(of: "."), let zone = s[dot...].firstIndex(where: { $0 == "Z" || $0 == "+" || $0 == "-" }) {
      let fraction = s[s.index(after: dot)..<zone].prefix(3)
      trimmed = String(s[..<dot]) + "." + fraction + String(s[zone...])
    }
    if let d = withFraction.date(from: trimmed) { return d }
    return plain.date(from: trimmed)
  }

  // ISO8601DateFormatter is thread-safe; building one per date made a 4,400-album sort slow.
  nonisolated(unsafe) private static let withFraction: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
  }()
  nonisolated(unsafe) private static let plain: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f
  }()
}
