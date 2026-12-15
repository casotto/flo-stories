import Foundation

// MARK: - Event

/// A v1 listening event. Until the v2 log (2026-12-14) each line of the log was one
/// `ListeningEvent`; those lines stay in the file and still decode. Now the player
/// writes v2 records (`ListeningRecord`: play/seg/seek/read) and these events are
/// derived from them (`ListeningDerivation`), so the classification rules can change
/// without losing data.
///
/// Event kinds:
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
///
/// The file holds v1 lines (`ListeningEvent`, no `t` field, written before v2) and v2
/// records (`t` = play/seg/seek/read, `v: 2`). Only v2 is written now. Next to it,
/// `current-play.json` holds the open play (see `ListeningTracker.snapshot`) so a play
/// cut short by the app being killed is closed with `end: "kill"` at the next launch.
public final class ListeningLog {
  public let fileURL: URL
  /// The open play, rewritten every few seconds while a song plays.
  public let openPlayURL: URL
  private let queue = DispatchQueue(label: "StoriesKit.ListeningLog", qos: .utility)

  public init(fileURL: URL) {
    self.fileURL = fileURL
    self.openPlayURL = fileURL.deletingLastPathComponent().appendingPathComponent(
      "current-play.json")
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

  /// v2: dates in UTC with milliseconds.
  static let encoder: JSONEncoder = {
    let e = JSONEncoder()
    e.dateEncodingStrategy = .custom { date, encoder in
      var c = encoder.singleValueContainer()
      try c.encode(ListeningDates.millis.string(from: date))
    }
    e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return e
  }()

  /// v1 lines keep their old shape (whole seconds), e.g. the DEBUG seed file.
  static let v1Encoder: JSONEncoder = {
    let e = JSONEncoder()
    e.dateEncodingStrategy = .iso8601
    e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return e
  }()

  /// Reads both date shapes.
  static let decoder: JSONDecoder = {
    let d = JSONDecoder()
    d.dateDecodingStrategy = .custom(ListeningDates.decode)
    return d
  }()

  /// One record as the JSON line it is written as (no newline).
  public static func line(_ record: ListeningRecord) -> String? {
    let enc: JSONEncoder
    if case .v1 = record { enc = v1Encoder } else { enc = encoder }
    return (try? enc.encode(record)).map { String(decoding: $0, as: UTF8.self) }
  }

  // MARK: Writing

  /// Queues the records for writing and returns at once.
  public func append(_ records: [ListeningRecord]) {
    guard !records.isEmpty else { return }
    queue.async { [fileURL] in
      Self.write(records, to: fileURL)
    }
  }

  public func append(_ record: ListeningRecord) { append([record]) }

  /// v1 events (the DEBUG seed file); the player writes v2 records only.
  public func append(_ events: [ListeningEvent]) { append(events.map(ListeningRecord.v1)) }

  public func append(_ event: ListeningEvent) { append([event]) }

  /// Writes (or with nil removes) the open play, off the caller's thread.
  public func saveOpenPlay(_ snapshot: OpenPlay?) {
    queue.async { [openPlayURL] in Self.writeOpenPlay(snapshot, to: openPlayURL) }
  }

  /// Closes a play left open by a killed app: appends its last segment and the play
  /// with `end: "kill"`, then removes the file. Call once at launch, before the tracker
  /// saves anything (appends are queued in call order).
  public func recoverOpenPlay(newID: @escaping () -> String = { UUID().uuidString }) {
    queue.async { [fileURL, openPlayURL] in
      guard let snapshot = Self.readOpenPlay(openPlayURL) else { return }
      Self.write(snapshot.killRecords(newID: newID), to: fileURL)
      try? FileManager.default.removeItem(at: openPlayURL)
    }
  }

  /// Blocks until every queued write has reached the disk (tests, debug dump).
  public func flush() { queue.sync {} }

  // MARK: Reading

  /// Every line that decodes, in file order.
  public func readRecords() -> [ListeningRecord] {
    queue.sync { Self.read(fileURL) }
  }

  /// The open play on disk, if any (the song playing right now, or one killed).
  public func readOpenPlay() -> OpenPlay? {
    queue.sync { Self.readOpenPlay(openPlayURL) }
  }

  /// The log as v1 events: old lines as they are, v2 plays turned back into
  /// start/repeat/skip/complete (`ListeningDerivation`), plus the opening of the play
  /// that is open right now. What `ListeningSummary` consumes.
  public func readAll(rules: ListeningRules = .default) -> [ListeningEvent] {
    let (records, open) = queue.sync { (Self.read(fileURL), Self.readOpenPlay(openPlayURL)) }
    return ListeningDerivation.events(from: records, open: open, rules: rules)
  }

  /// `readAll` off the caller's thread, delivered on `callbackQueue`.
  public func readAll(
    callbackQueue: DispatchQueue, rules: ListeningRules = .default,
    _ completion: @escaping ([ListeningEvent]) -> Void
  ) {
    queue.async { [fileURL, openPlayURL] in
      let events = ListeningDerivation.events(
        from: Self.read(fileURL), open: Self.readOpenPlay(openPlayURL), rules: rules)
      callbackQueue.async { completion(events) }
    }
  }

  static func read(_ url: URL) -> [ListeningRecord] {
    guard let data = try? Data(contentsOf: url) else { return [] }
    return data.split(separator: UInt8(ascii: "\n")).compactMap {
      try? decoder.decode(ListeningRecord.self, from: Data($0))
    }
  }

  static func readOpenPlay(_ url: URL) -> OpenPlay? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    return try? decoder.decode(OpenPlay.self, from: data)
  }

  static func writeOpenPlay(_ snapshot: OpenPlay?, to url: URL) {
    guard let snapshot else {
      try? FileManager.default.removeItem(at: url)
      return
    }
    guard let data = try? encoder.encode(snapshot) else { return }
    try? FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? data.write(to: url, options: .atomic)
  }

  static func write(_ records: [ListeningRecord], to url: URL) {
    var data = Data()
    for record in records {
      guard let line = line(record) else { continue }
      data.append(contentsOf: Array(line.utf8))
      data.append(UInt8(ascii: "\n"))
    }
    guard !data.isEmpty else { return }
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
public struct ListeningTrack: Codable, Equatable {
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

  var knownDuration: Double? { duration.isFinite && duration > 0 ? duration : nil }
}

/// Where a play comes from, fixed when its song becomes current.
public struct PlayContext: Codable, Equatable {
  public var storyId: String?
  /// The reader's top block in the story, when the play comes from a story.
  public var storyBlock: String?
  /// story | album | queue | shuffle | search | other.
  public var source: String?

  public init(storyId: String? = nil, storyBlock: String? = nil, source: String? = nil) {
    self.storyId = storyId
    self.storyBlock = storyBlock
    self.source = source
  }
}

/// Device state sampled when a play opens.
public struct PlayEnvironment: Codable, Equatable {
  public var offline: Bool?
  public var route: String?
  public var device: String?
  public var app: String?

  public init(offline: Bool? = nil, route: String? = nil, device: String? = nil, app: String? = nil)
  {
    self.offline = offline
    self.route = route
    self.device = device
    self.app = app
  }
}

/// The play that is running: what the tracker knows before the `play` record can be
/// written. Saved as `current-play.json` so a killed app loses at most a few seconds.
public struct OpenPlay: Codable, Equatable {
  public var id: String
  public var track: ListeningTrack
  public var context: PlayContext
  public var environment: PlayEnvironment
  public var startedAt: Date
  public var startPos: Double
  /// Position and wall clock of the last tick (or seek).
  public var lastPos: Double
  public var lastAt: Date
  /// Start of the stretch being heard right now; nil while paused.
  public var segFrom: Double?
  /// Seconds heard in the segments already closed.
  public var heard: Double

  /// The `play` record for this play, left at `endPos`.
  public func record(endedAt: Date, end: PlayEnd, endPos: Double) -> PlayRecord {
    PlayRecord(
      id: id, songId: track.songId, title: track.title, artist: track.artist, album: track.album,
      albumId: track.albumId, artistId: track.artistId, duration: track.knownDuration,
      startedAt: startedAt, endedAt: endedAt, end: end, startPos: roundPosition(startPos),
      endPos: roundPosition(endPos), storyId: context.storyId, storyBlock: context.storyBlock,
      source: context.source, offline: environment.offline, route: environment.route,
      device: environment.device, app: environment.app)
  }

  /// What to write when the app was killed with this play open: the open stretch up
  /// to the last tick, then the play with `end: "kill"` ended at the last tick.
  public func killRecords(newID: () -> String = { UUID().uuidString }) -> [ListeningRecord] {
    var out: [ListeningRecord] = []
    if let from = segFrom, roundPosition(lastPos) > roundPosition(from) {
      out.append(
        .seg(
          SegmentRecord(
            id: newID(), play: id, from: roundPosition(from), to: roundPosition(lastPos), at: lastAt,
            why: .leave)))
    }
    out.append(.play(record(endedAt: lastAt, end: .kill, endPos: lastPos)))
    return out
  }

  /// Seconds heard so far, the open stretch included.
  public var heardSoFar: Double { heard + max(0, (segFrom.map { lastPos - $0 }) ?? 0) }
}

/// Turns player callbacks into v2 records (`play`, `seg`, `seek`). Pure state machine:
/// no clocks, no I/O, not thread-safe (drive it from one thread, the main one in the app).
///
/// - `setTrack` when the current song changes (or the same song restarts). It closes
///   the running play, if any, at `finalPosition` (where the outgoing item actually
///   was) and makes the new song current. Nothing is written for the new song yet.
/// - `tick` about once a second with the player position. The first tick while
///   playing opens the play (in memory: the `play` record is written when it ends), so
///   a queue restored at launch but never played writes nothing. A tick that is not
///   playing closes the heard stretch (`seg`, why `pause`). A position jump larger than
///   `maxTickStep` (or back more than `backJitter`) closes the stretch (why `seek`)
///   and writes a `seek`.
/// - `seek` when the user seeks: same as a detected jump, with the exact positions.
/// - `pause` when the user pauses (ticks may stop while paused).
/// - `finish` when playback stops without a new song (end of queue, queue cleared):
///   closes the play but keeps the song current, so playing it again opens a new play.
///
/// `snapshot` is the open play to persist; `revision` changes whenever a stretch or
/// play opens or closes, so the caller knows when to save it at once.
public final class ListeningTracker {
  public let rules: ListeningRules
  /// Makes record ids. Default: `UUID().uuidString` (upper case).
  public var newID: () -> String
  /// Sampled when a play opens.
  public var environment: () -> PlayEnvironment
  public private(set) var track: ListeningTrack?
  public private(set) var context = PlayContext()
  public private(set) var open: OpenPlay?
  public private(set) var revision = 0

  /// Small backward steps between ticks are clock jitter, not seeks.
  public var backJitter: Double = 1
  /// After an explicit seek, ticks this long that still report a position far from
  /// the target are stale (the player had not moved yet) and are ignored.
  public var seekSettle: TimeInterval = 2

  private var idlePosition: Double?
  private var seekGuard: (to: Double, at: Date)?

  public init(
    rules: ListeningRules = .default, newID: @escaping () -> String = { UUID().uuidString },
    environment: @escaping () -> PlayEnvironment = { PlayEnvironment() }
  ) {
    self.rules = rules
    self.newID = newID
    self.environment = environment
  }

  public var storyId: String? { context.storyId }
  public var snapshot: OpenPlay? { open }
  public var isPlayOpen: Bool { open != nil }
  public var playedSeconds: Double { open?.heardSoFar ?? 0 }
  /// Last position seen by `tick` or `seek`.
  public var position: Double? { open?.lastPos ?? idlePosition }

  public func setTrack(
    _ newTrack: ListeningTrack?, context: PlayContext = PlayContext(), finalPosition: Double?,
    at: Date, end: PlayEnd? = nil
  ) -> [ListeningRecord] {
    let closing = finish(finalPosition: finalPosition, at: at, end: end)
    track = newTrack.map { t in
      var t = t
      if !t.duration.isFinite { t.duration = 0 }
      return t
    }
    self.context = context
    idlePosition = nil
    seekGuard = nil
    return closing
  }

  /// v1-style call: the story is the whole context.
  public func setTrack(
    _ newTrack: ListeningTrack?, storyId: String?, finalPosition: Double?, at: Date,
    end: PlayEnd? = nil
  ) -> [ListeningRecord] {
    setTrack(
      newTrack, context: PlayContext(storyId: storyId), finalPosition: finalPosition, at: at, end: end
    )
  }

  public func tick(position: Double, isPlaying: Bool, at: Date) -> [ListeningRecord] {
    guard let track, position.isFinite else { return [] }
    if let g = seekGuard {
      if at.timeIntervalSince(g.at) < seekSettle, abs(position - g.to) > rules.maxTickStep {
        return []
      }
      seekGuard = nil
    }
    guard var p = open else {
      idlePosition = position
      guard isPlaying else { return [] }
      open = OpenPlay(
        id: newID(), track: track, context: context, environment: environment(), startedAt: at,
        startPos: position, lastPos: position, lastAt: at, segFrom: position, heard: 0)
      revision += 1
      return []
    }
    var out: [ListeningRecord] = []
    let step = position - p.lastPos
    if step > rules.maxTickStep || step < -backJitter {
      if let from = p.segFrom {
        closeSegment(&p, from: from, to: p.lastPos, at: at, why: .seek, into: &out)
      }
      out.append(seekRecord(p, from: p.lastPos, to: position, at: at))
      p.segFrom = isPlaying ? position : nil
      revision += 1
    } else if isPlaying {
      if p.segFrom == nil {
        p.segFrom = position
        revision += 1
      }
    } else if let from = p.segFrom {
      closeSegment(&p, from: from, to: step >= 0 ? position : p.lastPos, at: at, why: .pause, into: &out)
      p.segFrom = nil
      revision += 1
    }
    p.lastPos = position
    p.lastAt = at
    open = p
    return out
  }

  /// The user seeks from `from` (the player's position just before, when known) to `to`.
  public func seek(from: Double? = nil, to: Double, at: Date) -> [ListeningRecord] {
    guard to.isFinite else { return [] }
    guard var p = open else {
      idlePosition = to
      return []
    }
    let seekFrom = from.flatMap { $0.isFinite ? $0 : nil } ?? p.lastPos
    guard abs(to - seekFrom) >= 0.5 else { return [] }
    var out: [ListeningRecord] = []
    if let segFrom = p.segFrom {
      closeSegment(&p, from: segFrom, to: credited(seekFrom, p), at: at, why: .seek, into: &out)
      p.segFrom = to
    }
    out.append(seekRecord(p, from: seekFrom, to: to, at: at))
    p.lastPos = to
    p.lastAt = at
    open = p
    seekGuard = (to, at)
    revision += 1
    return out
  }

  /// The user paused at `position` (the player's own time, when known).
  public func pause(position: Double?, at: Date) -> [ListeningRecord] {
    guard var p = open, let from = p.segFrom else { return [] }
    var out: [ListeningRecord] = []
    let to = credited(position ?? p.lastPos, p)
    closeSegment(&p, from: from, to: to, at: at, why: .pause, into: &out)
    p.segFrom = nil
    p.lastPos = to
    p.lastAt = at
    open = p
    revision += 1
    return out
  }

  /// Closes the open play, if any: its last stretch, then the `play` record. Without an
  /// `end` reason: `end` when it was left at the end of the song, else `pick`.
  public func finish(finalPosition: Double?, at: Date, end: PlayEnd? = nil) -> [ListeningRecord] {
    idlePosition = nil
    seekGuard = nil
    guard var p = open else { return [] }
    let endPos = finalPosition.flatMap { $0.isFinite ? $0 : nil } ?? p.lastPos
    let reachedEnd = p.track.knownDuration.map { endPos >= $0 - rules.endWindow } ?? false
    var out: [ListeningRecord] = []
    if let from = p.segFrom {
      closeSegment(&p, from: from, to: credited(endPos, p), at: at, why: reachedEnd ? .end : .leave, into: &out)
      p.segFrom = nil
    }
    out.append(.play(p.record(endedAt: at, end: end ?? (reachedEnd ? .end : .pick), endPos: endPos)))
    open = nil
    revision += 1
    return out
  }

  /// `x` when it is a plausible forward step from the last tick (the partial second
  /// heard after it), else the last tick's position.
  private func credited(_ x: Double, _ p: OpenPlay) -> Double {
    let step = x - p.lastPos
    return step >= 0 && step <= rules.maxTickStep ? x : p.lastPos
  }

  private func closeSegment(
    _ p: inout OpenPlay, from: Double, to: Double, at: Date, why: SegmentEnd,
    into out: inout [ListeningRecord]
  ) {
    let f = roundPosition(from), t = roundPosition(to)
    guard t > f else { return }
    p.heard += t - f
    out.append(.seg(SegmentRecord(id: newID(), play: p.id, from: f, to: t, at: at, why: why)))
  }

  private func seekRecord(_ p: OpenPlay, from: Double, to: Double, at: Date) -> ListeningRecord {
    .seek(SeekRecord(id: newID(), play: p.id, from: roundPosition(from), to: roundPosition(to), at: at))
  }
}

// MARK: - Recorder

/// Glue between the tracker and the store, so the app does the same thing everywhere:
/// append what the tracker emits and keep `current-play.json` fresh (at once when a
/// stretch or play opens or closes, else at most every `persistEvery` seconds).
public final class ListeningRecorder {
  public let log: ListeningLog
  public let tracker: ListeningTracker
  public var persistEvery: TimeInterval = 5

  private var savedRevision = -1
  private var savedAt: Date?

  public init(log: ListeningLog, tracker: ListeningTracker) {
    self.log = log
    self.tracker = tracker
  }

  /// Appends `records` and saves the open play when needed.
  public func commit(_ records: [ListeningRecord], at: Date) {
    log.append(records)
    let structural = tracker.revision != savedRevision
    let stale = tracker.snapshot != nil && (savedAt.map { at.timeIntervalSince($0) >= persistEvery } ?? true)
    guard structural || stale else { return }
    log.saveOpenPlay(tracker.snapshot)
    savedRevision = tracker.revision
    savedAt = at
  }
}
