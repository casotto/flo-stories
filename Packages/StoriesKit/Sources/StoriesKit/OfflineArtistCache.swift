import Foundation

/// An artist's info and full album list as the server returned them when a story was
/// saved for offline. Generic so the package does not depend on flo's `Artist`/`Album`.
public struct OfflineArtistRecord<Artist: Codable, Album: Codable>: Codable {
  public let artistID: String
  public let name: String
  public let cachedAt: Date
  /// `nil` when only the album list could be fetched.
  public let artist: Artist?
  public let albums: [Album]

  public init(artistID: String, name: String, cachedAt: Date = Date(), artist: Artist?, albums: [Album]) {
    self.artistID = artistID
    self.name = name
    self.cachedAt = cachedAt
    self.artist = artist
    self.albums = albums
  }
}

public enum OfflineArtistCacheDefaults {
  /// `Application Support/StoriesKit/artists/`: not Caches, so the OS does not purge
  /// it before a subway ride.
  public static func directory() -> URL {
    let base =
      FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? FileManager.default.temporaryDirectory
    return base.appendingPathComponent("StoriesKit", isDirectory: true)
      .appendingPathComponent("artists", isDirectory: true)
  }
}

/// One JSON file per artist id.
public struct OfflineArtistCache<Artist: Codable, Album: Codable> {
  public typealias Record = OfflineArtistRecord<Artist, Album>

  public let directory: URL

  public init(directory: URL = OfflineArtistCacheDefaults.directory()) {
    self.directory = directory
  }

  func fileURL(artistID: String) -> URL {
    let safe =
      artistID.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? UUID().uuidString
    return directory.appendingPathComponent("artist-\(safe).json")
  }

  public func save(_ record: Record) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    try encoder.encode(record).write(to: fileURL(artistID: record.artistID), options: .atomic)
  }

  public func load(artistID: String) -> Record? {
    guard !artistID.isEmpty, let data = try? Data(contentsOf: fileURL(artistID: artistID)) else {
      return nil
    }
    return Self.decode(data)
  }

  /// The most recently cached record whose artist name folds to the same string
  /// (downloaded albums carry the artist name but not its id).
  public func load(named name: String) -> Record? {
    let target = StoryResolver.fold(name)
    guard !target.isEmpty else { return nil }
    return all().filter { StoryResolver.fold($0.name) == target }
      .max { $0.cachedAt < $1.cachedAt }
  }

  public func all() -> [Record] {
    let files =
      (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil))
      ?? []
    return files.filter { $0.pathExtension == "json" }
      .compactMap { try? Data(contentsOf: $0) }
      .compactMap(Self.decode)
  }

  private static func decode(_ data: Data) -> Record? {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try? decoder.decode(Record.self, from: data)
  }
}

/// One album on the offline artist page.
public struct OfflineArtistAlbum<Album> {
  public let album: Album
  /// On the device: it can be opened and played offline.
  public let isDownloaded: Bool

  public init(album: Album, isDownloaded: Bool) {
    self.album = album
    self.isDownloaded = isDownloaded
  }
}

public enum OfflineArtistAlbums {
  /// The artist page offline: every album of the cached list, in its order, marked
  /// downloaded when a downloaded album has the same id (or, after a re-tag changed
  /// the id, the same folded title). A downloaded album stands in for its cached entry,
  /// so opening it reads the local copy. Downloaded albums of this artist that are not
  /// in the cached list (no cache yet, or added later) come last.
  ///
  /// - Parameters:
  ///   - artistName: used to pick this artist's downloaded albums.
  ///   - artistNames: the artist names an album carries (album artist, artist).
  public static func merge<A>(
    cached: [A], downloaded: [A], artistName: String,
    id: (A) -> String, title: (A) -> String, artistNames: (A) -> [String]
  ) -> [OfflineArtistAlbum<A>] {
    let artist = StoryResolver.fold(artistName)
    let cachedIDs = Set(cached.map(id))
    let mine = downloaded.filter { album in
      cachedIDs.contains(id(album))
        || artistNames(album).contains { !artist.isEmpty && StoryResolver.fold($0) == artist }
    }

    var used = Set<String>()
    var rows: [OfflineArtistAlbum<A>] = cached.map { album in
      let match =
        mine.first { id($0) == id(album) }
        ?? mine.first {
          !used.contains(id($0)) && !cachedIDs.contains(id($0))
            && StoryResolver.fold(title($0)) == StoryResolver.fold(title(album))
        }
      if let match {
        used.insert(id(match))
        return OfflineArtistAlbum(album: match, isDownloaded: true)
      }
      return OfflineArtistAlbum(album: album, isDownloaded: false)
    }
    for album in mine where !used.contains(id(album)) {
      used.insert(id(album))
      rows.append(OfflineArtistAlbum(album: album, isDownloaded: true))
    }
    return rows
  }
}
