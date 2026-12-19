// The Library's Labels list: order and search, independent of the app's label type.
import Foundation

public enum LabelListOrder: String, CaseIterable, Identifiable, Sendable {
  /// Most albums you own first: the labels that shaped your library.
  case mostAlbums
  case name

  public var id: String { rawValue }
  public var title: String { self == .mostAlbums ? "Most albums" : "A–Z" }
}

public enum LabelList {
  /// Filters by `query` (case- and accent-insensitive, any part of the name) and orders.
  /// Ties on album count fall back to name.
  public static func arrange<T>(
    _ items: [T], query: String, order: LabelListOrder,
    name: (T) -> String, albums: (T) -> Int
  ) -> [T] {
    let q = query.trimmingCharacters(in: .whitespaces)
    let matched = q.isEmpty ? items : items.filter {
      name($0).range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }
    func byName(_ a: T, _ b: T) -> Bool {
      name(a).compare(name(b), options: [.caseInsensitive, .diacriticInsensitive]) == .orderedAscending
    }
    switch order {
    case .name:
      return matched.sorted(by: byName)
    case .mostAlbums:
      return matched.sorted { albums($0) != albums($1) ? albums($0) > albums($1) : byName($0, $1) }
    }
  }
}
