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
  public static func resolve<A: StoryResolvableAlbum>(_ ref: StoryAlbumRef, in albums: [A]) -> A? {
    let title = fold(ref.title)
    let artist = fold(ref.artist)
    let byTitle = albums.filter { fold($0.name) == title }
    return byTitle.first(where: {
      let a = fold($0.albumArtist), b = fold($0.artist)
      return a.contains(artist) || artist.contains(a) || b.contains(artist)
    }) ?? (byTitle.count == 1 ? byTitle.first : nil)
  }
}
