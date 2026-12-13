import Foundation

/// One album of a story that was saved for offline listening.
public struct OfflineAlbumEntry: Codable, Hashable {
  /// The story block id of the album (`a:<folded artist>/<folded title>`). Stable across
  /// stories and launches, so it also resolves the album when the library is unreachable.
  public let albumKey: String
  /// The Navidrome album id at the time of saving.
  public let albumID: String
  /// Track (media file) ids of the album at the time of saving.
  public let trackIDs: [String]

  public init(albumKey: String, albumID: String, trackIDs: [String]) {
    self.albumKey = albumKey
    self.albumID = albumID
    self.trackIDs = trackIDs
  }
}

/// An artist of a saved story whose info and album list were cached for offline
/// (see `OfflineArtistCache`).
public struct OfflineArtistEntry: Codable, Hashable {
  /// The Navidrome artist id at the time of saving.
  public let artistID: String
  public let name: String

  public init(artistID: String, name: String) {
    self.artistID = artistID
    self.name = name
  }
}

/// A story the user saved for offline, with the albums it resolved to when saved.
public struct OfflineStoryEntry: Codable, Hashable {
  public let storyID: String
  public var savedAt: Date
  public var albums: [OfflineAlbumEntry]
  /// Artists of the saved albums (S6). Missing in manifests written before S6.
  public var artists: [OfflineArtistEntry]

  public init(
    storyID: String, savedAt: Date, albums: [OfflineAlbumEntry], artists: [OfflineArtistEntry] = []
  ) {
    self.storyID = storyID
    self.savedAt = savedAt
    self.albums = albums
    self.artists = artists
  }

  private enum CodingKeys: String, CodingKey { case storyID, savedAt, albums, artists }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    storyID = try c.decode(String.self, forKey: .storyID)
    savedAt = try c.decode(Date.self, forKey: .savedAt)
    albums = try c.decode([OfflineAlbumEntry].self, forKey: .albums)
    artists = try c.decodeIfPresent([OfflineArtistEntry].self, forKey: .artists) ?? []
  }
}

/// What has been saved for offline, per story. Small and JSON-encoded; the audio files
/// and their bookkeeping stay in the app (flo's downloads).
public struct OfflineManifest: Codable, Equatable {
  public private(set) var stories: [String: OfflineStoryEntry] = [:]

  public init() {}

  public func entry(for storyID: String) -> OfflineStoryEntry? { stories[storyID] }

  /// Adds or replaces one album of a story. Replacing keeps the album's position.
  public mutating func record(_ album: OfflineAlbumEntry, storyID: String, at date: Date = Date()) {
    var entry = stories[storyID] ?? OfflineStoryEntry(storyID: storyID, savedAt: date, albums: [])
    entry.savedAt = date
    if let i = entry.albums.firstIndex(where: { $0.albumKey == album.albumKey }) {
      entry.albums[i] = album
    } else {
      entry.albums.append(album)
    }
    stories[storyID] = entry
  }

  /// Adds or replaces (by artist id) one artist of a story. Does not touch `savedAt`.
  public mutating func recordArtist(_ artist: OfflineArtistEntry, storyID: String, at date: Date = Date()) {
    var entry = stories[storyID] ?? OfflineStoryEntry(storyID: storyID, savedAt: date, albums: [])
    if let i = entry.artists.firstIndex(where: { $0.artistID == artist.artistID }) {
      entry.artists[i] = artist
    } else {
      entry.artists.append(artist)
    }
    stories[storyID] = entry
  }

  /// Every artist of every saved story, once per artist id.
  public var allArtists: [OfflineArtistEntry] {
    var seen = Set<String>()
    return stories.keys.sorted().flatMap { stories[$0]!.artists }
      .filter { seen.insert($0.artistID).inserted }
  }

  public mutating func remove(storyID: String) { stories[storyID] = nil }

  /// The album id saved for an album block, from any story (most recently saved first).
  public func albumID(forKey albumKey: String) -> String? {
    stories.values.sorted { $0.savedAt > $1.savedAt }
      .lazy.compactMap { $0.albums.first(where: { $0.albumKey == albumKey })?.albumID }.first
  }
}

/// Reads and writes the manifest as one JSON file.
public struct OfflineManifestStore {
  public let url: URL

  public init(url: URL) { self.url = url }

  /// `Application Support/StoriesKit/offline-manifest.json`.
  public static func defaultURL() -> URL {
    let base =
      FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? FileManager.default.temporaryDirectory
    return base.appendingPathComponent("StoriesKit", isDirectory: true)
      .appendingPathComponent("offline-manifest.json")
  }

  /// An empty manifest when the file is missing or unreadable.
  public func load() -> OfflineManifest {
    guard let data = try? Data(contentsOf: url) else { return OfflineManifest() }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return (try? decoder.decode(OfflineManifest.self, from: data)) ?? OfflineManifest()
  }

  public func save(_ manifest: OfflineManifest) throws {
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(manifest).write(to: url, options: .atomic)
  }
}

/// How much of a story is available offline.
public struct StoryOfflineStatus: Equatable {
  public enum State: Equatable {
    /// Never saved (or saved with no resolvable albums).
    case notSaved
    /// Saved, some tracks still missing (downloading, or failed).
    case saving
    /// Every track of every saved album is on the device.
    case saved
  }

  public let downloadedTracks: Int
  public let totalTracks: Int
  public let downloadedAlbums: Int
  public let totalAlbums: Int

  public init(downloadedTracks: Int, totalTracks: Int, downloadedAlbums: Int, totalAlbums: Int) {
    self.downloadedTracks = downloadedTracks
    self.totalTracks = totalTracks
    self.downloadedAlbums = downloadedAlbums
    self.totalAlbums = totalAlbums
  }

  public static let notSaved = StoryOfflineStatus(
    downloadedTracks: 0, totalTracks: 0, downloadedAlbums: 0, totalAlbums: 0)

  public var state: State {
    if totalTracks == 0 { return .notSaved }
    return downloadedTracks >= totalTracks ? .saved : .saving
  }

  /// 0...1, for a progress ring.
  public var fraction: Double {
    totalTracks == 0 ? 0 : min(1, Double(downloadedTracks) / Double(totalTracks))
  }

  /// `downloadedTrackIDs` is every track id that is on the device (any album).
  public static func compute(entry: OfflineStoryEntry?, downloadedTrackIDs: Set<String>)
    -> StoryOfflineStatus
  {
    guard let entry else { return .notSaved }
    var tracks = 0, total = 0, albums = 0
    for album in entry.albums {
      let ids = Set(album.trackIDs)
      let done = ids.intersection(downloadedTrackIDs).count
      tracks += done
      total += ids.count
      if !ids.isEmpty && done == ids.count { albums += 1 }
    }
    return StoryOfflineStatus(
      downloadedTracks: tracks, totalTracks: total, downloadedAlbums: albums,
      totalAlbums: entry.albums.count)
  }
}
