import Foundation

// MARK: - Window

/// The time span a summary covers, counted back from "now".
public enum ListeningWindow: String, CaseIterable, Identifiable {
  case week, month, all

  public var id: String { rawValue }

  public var label: String {
    switch self {
    case .week: return "7 days"
    case .month: return "30 days"
    case .all: return "All"
    }
  }

  /// Earliest event time included, or nil for no limit.
  public func start(now: Date) -> Date? {
    switch self {
    case .week: return now.addingTimeInterval(-7 * 86_400)
    case .month: return now.addingTimeInterval(-30 * 86_400)
    case .all: return nil
    }
  }
}

// MARK: - Tally

/// Counts for one song, album or artist.
public struct ListeningTally: Equatable {
  public var starts = 0
  public var repeats = 0
  public var completes = 0
  public var skips = 0
  /// Latest `start`/`repeat` (or any event, when no opening is in range).
  public var lastPlayed: Date?
  /// Seconds heard, summed from the `played` of closing events (`skip`/`complete`).
  /// Plays left late but before the end write no closing event, so this is a floor.
  public var heard: Double = 0

  public init() {}

  /// Number of plays: every play opens with exactly one `start` or `repeat`.
  public var plays: Int { starts + repeats }

  /// The "loved" score:
  ///
  ///     score = plays + 2·repeats + 2·completes − 3·skips
  ///
  /// so a repeat counts 3 (it is also a play), a play heard to the end 3, a plain play 1,
  /// and a play that was skipped −2 (its start +1, the skip −3). Listening again and
  /// listening through weigh up; skipping weighs down more than one neutral play.
  public var score: Double {
    Double(plays) + 2 * Double(repeats) + 2 * Double(completes) - 3 * Double(skips)
  }

  mutating func add(_ e: ListeningEvent) {
    switch e.event {
    case .start: starts += 1
    case .repeat: repeats += 1
    case .complete: completes += 1
    case .skip: skips += 1
    }
    if let p = e.played, p.isFinite, p > 0 { heard += p }
    if lastPlayed.map({ e.at > $0 }) ?? true { lastPlayed = e.at }
  }
}

// MARK: - Rows

public struct SongStats: Identifiable, Equatable {
  /// `folded artist|folded album|folded title`, or `id:<songId>` without names.
  public let id: String
  public var title: String
  public var artist: String
  public var album: String
  public var tally = ListeningTally()
}

public struct AlbumStats: Identifiable, Equatable {
  /// `folded artist|folded album`, or `id:<albumId>` without names.
  public let id: String
  public var artist: String
  public var album: String
  /// Latest Navidrome album id seen (ids change on re-tag: resolve by names first).
  public var lastAlbumId: String?
  public var tally = ListeningTally()
  /// Songs of this album, best `score` first.
  public var songs: [SongStats] = []
  /// Stories that plays of this album were started from.
  public var storyIds: Set<String> = []

  /// The song with the most repeats (then plays), when it was played more than once.
  public var topSong: SongStats? {
    songs.max {
      ($0.tally.repeats, $0.tally.plays, $1.title) < ($1.tally.repeats, $1.tally.plays, $0.title)
    }.flatMap { $0.tally.plays > 1 ? $0 : nil }
  }
}

public struct ArtistStats: Identifiable, Equatable {
  /// Folded artist name.
  public let id: String
  public var artist: String
  public var tally = ListeningTally()
}

public struct StoryListening: Identifiable, Equatable {
  public let id: String  // story id
  /// Albums played from this story, counting only events attributed to it. Best score first.
  public var albums: [AlbumStats]
  public var tally: ListeningTally
}

// MARK: - Summary

/// Everything the "What I loved" screen shows, built from listening events.
/// Pure: give it events and a clock.
///
/// Songs, albums and artists are keyed by folded names (`StoryResolver.fold`), because
/// Navidrome ids change when files are re-tagged; ids are a fallback for events
/// without names. Names shown are those of the latest event.
public struct ListeningSummary: Equatable {
  public var window: ListeningWindow
  public var songs: [SongStats]
  public var albums: [AlbumStats]
  public var artists: [ArtistStats]
  public var stories: [StoryListening]

  public var isEmpty: Bool { albums.isEmpty && songs.isEmpty }

  /// Albums by "loved" score, best first; only those with a positive score.
  public var loved: [AlbumStats] { albums.filter { $0.tally.score > 0 } }

  /// Albums listened to more than once within 24 h: most repeats first, then score.
  public var mostRepeated: [AlbumStats] {
    albums.filter { $0.tally.repeats > 0 }.sorted {
      ($0.tally.repeats, $0.tally.score) > ($1.tally.repeats, $1.tally.score)
    }
  }

  /// Albums with songs heard to the end: most completes first, then score.
  public var completed: [AlbumStats] {
    albums.filter { $0.tally.completes > 0 }.sorted {
      ($0.tally.completes, $0.tally.score) > ($1.tally.completes, $1.tally.score)
    }
  }

  /// Albums skipped at least as often as heard through: most skips first, then the
  /// lowest score.
  public var skipped: [AlbumStats] {
    albums.filter { $0.tally.skips > 0 && $0.tally.skips >= $0.tally.completes }.sorted {
      ($0.tally.skips, -$0.tally.score) > ($1.tally.skips, -$1.tally.score)
    }
  }

  public static let empty = ListeningSummary(
    window: .all, songs: [], albums: [], artists: [], stories: [])

  public static func build(
    _ events: [ListeningEvent], window: ListeningWindow = .all, now: Date = Date()
  ) -> ListeningSummary {
    let from = window.start(now: now)
    let inRange = events.filter { e in from.map { e.at >= $0 } ?? true }
    let albums = aggregateAlbums(inRange)
    let songs = albums.flatMap(\.songs).sorted(by: better)

    var artistMap: [String: ArtistStats] = [:]
    var artistLatest: [String: Date] = [:]
    for e in inRange {
      let name = e.artist ?? ""
      let key = name.isEmpty ? "id:" + (e.artistId ?? "?") : StoryResolver.fold(name)
      var row = artistMap[key] ?? ArtistStats(id: key, artist: name)
      if artistLatest[key].map({ e.at >= $0 }) ?? true, !name.isEmpty {
        row.artist = name
        artistLatest[key] = e.at
      }
      row.tally.add(e)
      artistMap[key] = row
    }

    var byStory: [String: [ListeningEvent]] = [:]
    for e in inRange { if let s = e.storyId, !s.isEmpty { byStory[s, default: []].append(e) } }
    let stories = byStory.map { id, evs -> StoryListening in
      var tally = ListeningTally()
      evs.forEach { tally.add($0) }
      return StoryListening(id: id, albums: aggregateAlbums(evs), tally: tally)
    }
    .sorted { ($0.tally.lastPlayed ?? .distantPast, $1.id) > ($1.tally.lastPlayed ?? .distantPast, $0.id) }

    return ListeningSummary(
      window: window, songs: songs, albums: albums,
      artists: artistMap.values.sorted {
        ($0.tally.score, $1.artist) > ($1.tally.score, $0.artist)
      }, stories: stories)
  }

  /// Best first: score, then plays, then most recent, then name (stable output).
  static func better<T: Ranked>(_ a: T, _ b: T) -> Bool {
    if a.tally.score != b.tally.score { return a.tally.score > b.tally.score }
    if a.tally.plays != b.tally.plays { return a.tally.plays > b.tally.plays }
    let la = a.tally.lastPlayed ?? .distantPast, lb = b.tally.lastPlayed ?? .distantPast
    if la != lb { return la > lb }
    return a.id < b.id
  }

  static func albumKey(_ e: ListeningEvent) -> String {
    let artist = e.artist ?? "", album = e.album ?? ""
    if artist.isEmpty && album.isEmpty { return "id:" + (e.albumId ?? "?") }
    return StoryResolver.fold(artist) + "|" + StoryResolver.fold(album)
  }

  static func songKey(_ e: ListeningEvent) -> String {
    guard let title = e.title, !title.isEmpty else { return "id:" + e.songId }
    return albumKey(e) + "|" + StoryResolver.fold(title)
  }

  static func aggregateAlbums(_ events: [ListeningEvent]) -> [AlbumStats] {
    var albums: [String: AlbumStats] = [:]
    var songs: [String: [String: SongStats]] = [:]
    var latest: [String: Date] = [:]
    for e in events {
      let ak = albumKey(e), sk = songKey(e)
      var album = albums[ak] ?? AlbumStats(id: ak, artist: e.artist ?? "", album: e.album ?? "")
      var song =
        songs[ak]?[sk]
        ?? SongStats(id: sk, title: e.title ?? "", artist: e.artist ?? "", album: e.album ?? "")
      // Names (and the album id) come from the latest event: re-tags win.
      if latest[ak].map({ e.at >= $0 }) ?? true {
        latest[ak] = e.at
        if let a = e.artist, !a.isEmpty { album.artist = a }
        if let a = e.album, !a.isEmpty { album.album = a }
        if let id = e.albumId, !id.isEmpty { album.lastAlbumId = id }
      }
      if let t = e.title, !t.isEmpty, song.tally.lastPlayed.map({ e.at >= $0 }) ?? true {
        song.title = t
      }
      album.tally.add(e)
      song.tally.add(e)
      if let s = e.storyId, !s.isEmpty { album.storyIds.insert(s) }
      albums[ak] = album
      songs[ak, default: [:]][sk] = song
    }
    return albums.values.map { a in
      var a = a
      a.songs = (songs[a.id] ?? [:]).values.sorted(by: better)
      return a
    }
    .sorted(by: better)
  }
}

protocol Ranked {
  var id: String { get }
  var tally: ListeningTally { get }
}
extension SongStats: Ranked {}
extension AlbumStats: Ranked {}
extension ArtistStats: Ranked {}

// MARK: - Synthetic log (screenshots)

/// A realistic synthetic listening history, for DEBUG screenshots of the "What I loved"
/// screen. Deterministic for a given input. Never write it over a real log.
public enum ListeningSeed {
  public struct AlbumSpec {
    public var artist: String
    public var album: String
    public var tracks: [String]
    public init(artist: String, album: String, tracks: [String]) {
      self.artist = artist
      self.album = album
      self.tracks = tracks
    }
  }

  /// Albums from the story, given different fates over the last `days` days:
  /// the first two are loved (heard through, some songs repeated), a few are heard
  /// once, the last ones skipped after a few seconds. One album is also played
  /// outside any story.
  public static func events(
    albums: [AlbumSpec], storyId: String, now: Date = Date(), days: Int = 12
  ) -> [ListeningEvent] {
    var out: [ListeningEvent] = []
    var lastStart: [String: Date] = [:]
    var clock = now.addingTimeInterval(-Double(days) * 86_400)
    let duration: Double = 210

    func play(_ spec: AlbumSpec, _ index: Int, track: Int, heard: Double, story: String?) {
      let title = spec.tracks.isEmpty ? "Track \(track + 1)" : spec.tracks[track % spec.tracks.count]
      let songId = "seed-\(index)-\(track)"
      let open = ListeningClassifier.opening(at: clock, previousStart: lastStart[songId])
      lastStart[songId] = clock
      func ev(_ kind: ListeningEvent.Kind, position: Double, played: Double?) -> ListeningEvent {
        ListeningEvent(
          songId: songId, albumId: "seed-album-\(index)", artistId: "seed-artist-\(index)",
          storyId: story, event: kind, position: position, at: clock, played: played,
          duration: duration, title: title, artist: spec.artist, album: spec.album)
      }
      out.append(ev(open, position: 0, played: nil))
      clock += heard
      if let close = ListeningClassifier.closing(
        played: heard, duration: duration, finalPosition: heard)
      {
        out.append(ev(close, position: heard, played: heard))
      }
      clock += 2
    }

    for day in 0..<days {
      clock = now.addingTimeInterval(-Double(days - day) * 86_400 + 8 * 3600)  // 8 am commute
      for (i, spec) in albums.enumerated() {
        switch i {
        case 0:  // loved: most days, whole album, then the favourite song again
          guard day % 2 == 0 || day > days - 4 else { continue }
          for t in 0..<4 { play(spec, i, track: t, heard: duration, story: storyId) }
          play(spec, i, track: 1, heard: duration, story: storyId)
        case 1:  // loved later: discovered in the second week
          guard day >= days / 2 else { continue }
          for t in 0..<3 { play(spec, i, track: t, heard: duration, story: storyId) }
          if day % 2 == 1 { play(spec, i, track: 2, heard: duration, story: nil) }
        case 2, 3:  // heard once or twice, left late in the last song
          guard day == i || day == days - 2 else { continue }
          for t in 0..<2 { play(spec, i, track: t, heard: duration, story: storyId) }
          play(spec, i, track: 2, heard: 150, story: storyId)
        case 4, 5:  // skipped: tried, a few seconds each
          guard day == i || day == days - 3 else { continue }
          for t in 0..<3 { play(spec, i, track: t, heard: 9 + Double(t * 4), story: storyId) }
        default:
          continue
        }
      }
    }
    return out.filter { $0.at <= now }
  }
}

// MARK: - From v2 records

extension ListeningSummary {
  /// The summary of a log that holds v1 events and v2 records: v2 plays are turned
  /// back into start/repeat/skip/complete first (`ListeningDerivation`).
  public static func build(
    records: [ListeningRecord], open: OpenPlay? = nil, window: ListeningWindow = .all,
    now: Date = Date(), rules: ListeningRules = .default
  ) -> ListeningSummary {
    build(ListeningDerivation.events(from: records, open: open, rules: rules), window: window, now: now)
  }
}
