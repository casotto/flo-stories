import Foundation

/// What the resolver needs to know about a library album. The app makes flo's
/// `Album` conform; tests use a plain struct.
public protocol StoryResolvableAlbum {
  var name: String { get }
  var albumArtist: String { get }
  var artist: String { get }
}

public enum StoryResolver {
  /// Lowercase, strip diacritics and everything that is not a letter or digit.
  public static func fold(_ s: String) -> String {
    let folded = s.folding(
      options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    return String(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
  }

  /// Navidrome album IDs change when files are re-tagged, so stories name albums by
  /// artist + title and are matched here at display time.
  ///
  /// Scans the whole list: fine for one lookup. For many (a story reader, on every
  /// redraw), build a `StoryAlbumIndex` once per library instead.
  public static func resolve<A: StoryResolvableAlbum>(_ ref: StoryAlbumRef, in albums: [A]) -> A? {
    let title = fold(ref.title)
    let candidates = albums.lazy.filter { fold($0.name) == title }.map {
      StoryAlbumIndex<A>.Entry(album: $0, albumArtist: fold($0.albumArtist), artist: fold($0.artist))
    }
    return pick(Array(candidates), artist: fold(ref.artist))
  }

  /// Among the albums whose folded title matches: the first whose artist matches,
  /// else the only one.
  static func pick<A>(_ byTitle: [StoryAlbumIndex<A>.Entry], artist: String) -> A? {
    byTitle.first(where: {
      $0.albumArtist.contains(artist) || artist.contains($0.albumArtist) || $0.artist.contains(artist)
    })?.album ?? (byTitle.count == 1 ? byTitle.first?.album : nil)
  }
}

/// The library folded once, by title: `resolve` costs one dictionary lookup instead
/// of folding every album in the library. Same answers as `StoryResolver.resolve`.
public struct StoryAlbumIndex<A: StoryResolvableAlbum> {
  struct Entry {
    let album: A
    let albumArtist: String
    let artist: String
  }

  private let byTitle: [String: [Entry]]

  public init(_ albums: [A]) {
    var map: [String: [Entry]] = [:]
    for album in albums {
      let entry = Entry(
        album: album, albumArtist: StoryResolver.fold(album.albumArtist),
        artist: StoryResolver.fold(album.artist))
      map[StoryResolver.fold(album.name), default: []].append(entry)
    }
    byTitle = map
  }

  public func resolve(_ ref: StoryAlbumRef) -> A? {
    guard let candidates = byTitle[StoryResolver.fold(ref.title)] else { return nil }
    return StoryResolver.pick(candidates, artist: StoryResolver.fold(ref.artist))
  }
}
