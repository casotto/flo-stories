import Foundation

// MARK: - Event

/// One line of the listening log. The log is append-only JSON lines; each line is
/// one `ListeningEvent`.
///
/// Event kinds (see `ListeningTracker` for when each is written):
/// - `start`: a song began playing (first second of actual playback).
/// - `repeat`: like `start`, but the same song had a `start`/`repeat` less than 24 h
///   earlier. A play opens with exactly one of `start` or `repeat`, never both, so
///   "number of plays" = starts + repeats.
/// - `skip`: the song was left after playing < 30 s or < 50 % of its duration.
/// - `complete`: the song played to its end (natural advance, gapless or crossfade,
///   or the user moving on in the last seconds) with at least 50 % actually heard.
///
/// A play that was heard for ≥ 30 s and ≥ 50 % but left before the end gets no
/// closing event (neither skip nor complete).
public struct ListeningEvent: Codable, Equatable {
  public enum Kind: String, Codable {
    case start, skip, complete
    case `repeat`
  }

  public var songId: String
  public var albumId: String?
  public var artistId: String?
  /// The story the play was started from, if any.
  public var storyId: String?
  public var event: Kind
  /// Seconds into the song: where playback began (`start`/`repeat`) or where it was
  /// left (`skip`/`complete`).
  public var position: Double
  public var at: Date
  /// Seconds actually heard in this play (closing events only).
  public var played: Double?
  /// Song duration in seconds, when known.
  public var duration: Double?
  /// Names, because Navidrome IDs change when files are re-tagged.
  public var title: String?
  public var artist: String?
  public var album: String?

  public init(
    songId: String, albumId: String? = nil, artistId: String? = nil, storyId: String? = nil,
    event: Kind, position: Double, at: Date, played: Double? = nil, duration: Double? = nil,
    title: String? = nil, artist: String? = nil, album: String? = nil
  ) {
    self.songId = songId
    self.albumId = albumId
    self.artistId = artistId
    self.storyId = storyId
    self.event = event
    self.position = position
    self.at = at
    self.played = played
    self.duration = duration
    self.title = title
    self.artist = artist
    self.album = album
  }
}

// MARK: - Store

/// Append-only JSON-lines store. Appends run on a private serial queue so callers
/// (the player, on the main thread) never wait on disk. Reads skip lines that do not
/// decode, so a line cut short by a crash does not poison the file; the next append
/// starts on a fresh line.
public final class ListeningLog {
  public let fileURL: URL
  private let queue = DispatchQueue(label: "StoriesKit.ListeningLog", qos: .utility)

  public init(fileURL: URL) {
    self.fileURL = fileURL
  }

  /// `Application Support/ListeningLog/listening.jsonl`.
  public static func defaultFileURL() -> URL {
    let base =
      (try? FileManager.default.url(
        for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
      ?? FileManager.default.temporaryDirectory
    return base.appendingPathComponent("ListeningLog", isDirectory: true)
      .appendingPathComponent("listening.jsonl")
  }

  static let encoder: JSONEncoder = {
    let e = JSONEncoder()
    e.dateEncodingStrategy = .iso8601
    e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return e
  }()

  static let decoder: JSONDecoder = {
    let d = JSONDecoder()
    d.dateDecodingStrategy = .iso8601
    return d
  }()

  /// Queues the events for writing and returns at once.
  public func append(_ events: [ListeningEvent]) {
    guard !events.isEmpty else { return }
    queue.async { [fileURL] in
      Self.write(events, to: fileURL)
    }
  }

  public func append(_ event: ListeningEvent) { append([event]) }

  /// Blocks until every queued append has reached the file (tests, debug dump).
  public func flush() { queue.sync {} }

  /// All events that decode, in file order.
  public func readAll() -> [ListeningEvent] {
    queue.sync { Self.read(fileURL) }
  }

  /// Reads off the caller's thread and delivers the events on `callbackQueue`.
  public func readAll(callbackQueue: DispatchQueue, _ completion: @escaping ([ListeningEvent]) -> Void) {
    queue.async { [fileURL] in
      let events = Self.read(fileURL)
      callbackQueue.async { completion(events) }
    }
  }

  static func read(_ url: URL) -> [ListeningEvent] {
    guard let data = try? Data(contentsOf: url) else { return [] }
    return data.split(separator: UInt8(ascii: "\n")).compactMap {
      try? decoder.decode(ListeningEvent.self, from: Data($0))
    }
  }

  static func write(_ events: [ListeningEvent], to url: URL) {
    var data = Data()
    for event in events {
      guard let line = try? encoder.encode(event) else { continue }
      data.append(line)
      data.append(UInt8(ascii: "\n"))
    }
    let fm = FileManager.default
    if !fm.fileExists(atPath: url.path) {
      try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      fm.createFile(atPath: url.path, contents: data)
      return
    }
    guard let handle = try? FileHandle(forUpdating: url) else { return }
    defer { try? handle.close() }
    // A previous write cut short leaves no trailing newline: start a fresh line.
    if let end = try? handle.seekToEnd(), end > 0 {
      try? handle.seek(toOffset: end - 1)
      if let last = try? handle.read(upToCount: 1), last != Data([UInt8(ascii: "\n")]) {
        data.insert(UInt8(ascii: "\n"), at: 0)
      }
      _ = try? handle.seekToEnd()
    }
    try? handle.write(contentsOf: data)
  }
}

// MARK: - Classification

public struct ListeningRules: Equatable {
  /// A play heard for less than this many seconds is a skip...
  public var skipSeconds: Double = 30
  /// ...or for less than this fraction of the song.
  public var skipFraction: Double = 0.5
  /// Leaving the song this close to its end counts as reaching the end. Covers the
  /// one-second tick granularity and the user tapping next during the outro.
  public var endWindow: Double = 3
  /// Two starts of the same song closer than this make the second a `repeat`.
  public var repeatWindow: TimeInterval = 24 * 60 * 60
  /// Position jumps larger than this between two ticks are seeks (not heard).
  public var maxTickStep: Double = 5

  public init() {}
  public static let `default` = ListeningRules()
}

public enum ListeningClassifier {
  /// How a play that is being left ends. `played` is the time actually heard,
  /// `finalPosition` where the song was left.
  ///
  /// 1. Reached the end (within `endWindow`) and heard ≥ `skipFraction` → complete.
  ///    A natural (gapless or crossfade) advance lands here.
  /// 2. Heard < `skipSeconds` or < `skipFraction` → skip. Seeking to the end and
  ///    letting it run out is a skip: seek position is not listening.
  /// 3. Otherwise (a good part heard, left before the end) → nil.
  public static func closing(
    played: Double, duration: Double, finalPosition: Double, rules: ListeningRules = .default
  ) -> ListeningEvent.Kind? {
    let known = duration.isFinite && duration > 0
    let reachedEnd = known && finalPosition >= duration - rules.endWindow
    if reachedEnd && played >= rules.skipFraction * duration { return .complete }
    if played < rules.skipSeconds { return .skip }
    if known && played < rules.skipFraction * duration { return .skip }
    return nil
  }

  /// `repeat` when the same song opened less than `repeatWindow` before `at`.
  public static func opening(at: Date, previousStart: Date?, rules: ListeningRules = .default)
    -> ListeningEvent.Kind
  {
    if let previousStart, at.timeIntervalSince(previousStart) < rules.repeatWindow,
      at >= previousStart
    {
      return .repeat
    }
    return .start
  }
}

// MARK: - Tracker

/// What the tracker needs to know about the song that is current in the player.
public struct ListeningTrack: Equatable {
  public var songId: String
  public var albumId: String?
  public var artistId: String?
  public var duration: Double
  public var title: String?
  public var artist: String?
  public var album: String?

  public init(
    songId: String, albumId: String? = nil, artistId: String? = nil, duration: Double,
    title: String? = nil, artist: String? = nil, album: String? = nil
  ) {
    self.songId = songId
    self.albumId = albumId
    self.artistId = artistId
    self.duration = duration
    self.title = title
    self.artist = artist
    self.album = album
  }
}

/// Turns player callbacks into listening events. Pure state machine: no clocks, no
/// I/O, not thread-safe (drive it from one thread, the main one in the app).
///
/// - `setTrack` when the current song changes (or the same song restarts). It closes
///   the running play, if any, at `finalPosition` (where the outgoing item actually
///   was) and makes the new song current. Nothing is written for the new song yet.
/// - `tick` once a second with the player position. The first tick while playing
///   opens the play (`start`/`repeat`), so a queue restored at launch but never
///   played writes nothing. Forward steps up to `maxTickStep` while playing add to
///   the heard time; pauses add nothing, jumps are seeks.
/// - `seek` when the user seeks: moves the position without counting it as heard.
/// - `finish` when playback stops without a new song (end of queue, queue cleared):
///   closes the play but keeps the song current, so playing it again opens a new
///   play (a `repeat`).
public final class ListeningTracker {
  public let rules: ListeningRules
  public private(set) var track: ListeningTrack?
  public private(set) var storyId: String?
  /// Last `start`/`repeat` time per song, seeded from the log at launch.
  public private(set) var lastStartBySong: [String: Date]

  private var isOpen = false
  private var played: Double = 0
  private var lastPosition: Double?

  public init(rules: ListeningRules = .default, recentStarts: [String: Date] = [:]) {
    self.rules = rules
    self.lastStartBySong = recentStarts
  }

  /// Latest opening per song in `events`, for seeding a new tracker.
  public static func lastStarts(in events: [ListeningEvent]) -> [String: Date] {
    var result: [String: Date] = [:]
    for e in events where e.event == .start || e.event == .repeat {
      if let prev = result[e.songId], prev >= e.at { continue }
      result[e.songId] = e.at
    }
    return result
  }

  /// Merges starts read from disk after launch (the read is asynchronous).
  public func seed(recentStarts: [String: Date]) {
    lastStartBySong.merge(recentStarts) { max($0, $1) }
  }

  public var playedSeconds: Double { played }
  public var isPlayOpen: Bool { isOpen }
  /// Last position seen by `tick` or `seek` in the current play.
  public var position: Double? { lastPosition }

  public func setTrack(
    _ newTrack: ListeningTrack?, storyId: String?, finalPosition: Double?, at: Date
  ) -> [ListeningEvent] {
    let closing = finish(finalPosition: finalPosition, at: at)
    track = newTrack
    self.storyId = storyId
    lastPosition = nil
    return closing
  }

  public func tick(position: Double, isPlaying: Bool, at: Date) -> [ListeningEvent] {
    guard let track, position.isFinite else { return [] }
    var events: [ListeningEvent] = []
    if isPlaying && !isOpen {
      isOpen = true
      played = 0
      let kind = ListeningClassifier.opening(
        at: at, previousStart: lastStartBySong[track.songId], rules: rules)
      lastStartBySong[track.songId] = at
      events.append(event(kind, position: position, at: at, played: nil))
    } else if isOpen, isPlaying, let last = lastPosition {
      let step = position - last
      if step > 0 && step <= rules.maxTickStep { played += step }
    }
    lastPosition = position
    return events
  }

  public func seek(to position: Double) {
    lastPosition = position
  }

  public func finish(finalPosition: Double?, at: Date) -> [ListeningEvent] {
    guard let track, isOpen else { return [] }
    isOpen = false
    let position = finalPosition ?? lastPosition ?? 0
    // Credit the last partial second between the final tick and the end.
    if let last = lastPosition {
      let step = position - last
      if step > 0 && step <= rules.maxTickStep { played += step }
    }
    lastPosition = nil
    defer { played = 0 }
    guard
      let kind = ListeningClassifier.closing(
        played: played, duration: track.duration, finalPosition: position, rules: rules)
    else { return [] }
    return [event(kind, position: position, at: at, played: played)]
  }

  private func event(_ kind: ListeningEvent.Kind, position: Double, at: Date, played: Double?)
    -> ListeningEvent
  {
    let t = track!
    return ListeningEvent(
      songId: t.songId, albumId: t.albumId, artistId: t.artistId, storyId: storyId, event: kind,
      position: (position * 10).rounded() / 10, at: at,
      played: played.map { ($0 * 10).rounded() / 10 },
      duration: t.duration > 0 && t.duration.isFinite ? t.duration : nil,
      title: t.title, artist: t.artist, album: t.album)
  }
}
