import Foundation

/// Turns v2 records back into the v1 start/repeat/skip/complete events that
/// `ListeningSummary` ("What I loved") is built from. Pure.
///
/// For each `play` record:
/// - opening: `repeat` when the same song opened (v1 `start`/`repeat` or another
///   play) less than `repeatWindow` before, else `start`; at `startedAt`, position
///   `startPos`.
/// - closing: `ListeningClassifier.closing` with `played` = the summed length of the
///   play's `seg` records and the position where it was left (`endPos`); at `endedAt`.
///   Plays ended by `kill` get no closing event: the app dying says nothing about the
///   song (the v1 tracker wrote none either).
///
/// v1 lines pass through unchanged. `open` (the play running now) adds its opening.
/// Output is sorted by time (stable, so a closing and the next opening at the same
/// instant keep their order). Records with a repeated id count once.
public enum ListeningDerivation {
  public static func events(
    from records: [ListeningRecord], open: OpenPlay? = nil, rules: ListeningRules = .default
  ) -> [ListeningEvent] {
    var v1: [ListeningEvent] = []
    var plays: [PlayRecord] = []
    var heard: [String: Double] = [:]
    var seen = Set<String>()
    for record in records {
      if let id = record.id {
        guard seen.insert(id).inserted else { continue }
      }
      switch record {
      case .v1(let e): v1.append(e)
      case .play(let p): plays.append(p)
      case .seg(let s): heard[s.play, default: 0] += max(0, s.to - s.from)
      case .seek, .read: break
      }
    }

    // Every opening per song, v1 and v2, to find the one before each play.
    var openings: [String: [Date]] = [:]
    for e in v1 where e.event == .start || e.event == .repeat { openings[e.songId, default: []].append(e.at) }
    for p in plays { openings[p.songId, default: []].append(p.startedAt) }
    if let open, !seen.contains(open.id) { openings[open.track.songId, default: []].append(open.startedAt) }
    func previous(_ song: String, before t: Date) -> Date? {
      openings[song]?.filter { $0 < t }.max()
    }

    var derived: [ListeningEvent] = []
    for p in plays.sorted(by: { $0.startedAt < $1.startedAt }) {
      let kind = ListeningClassifier.opening(
        at: p.startedAt, previousStart: previous(p.songId, before: p.startedAt), rules: rules)
      derived.append(event(p, kind, position: p.startPos, at: p.startedAt, played: nil))
      guard p.end != .kill else { continue }
      let played = heard[p.id] ?? 0
      if let close = ListeningClassifier.closing(
        played: played, duration: p.duration ?? 0, finalPosition: p.endPos, rules: rules)
      {
        derived.append(event(p, close, position: p.endPos, at: p.endedAt, played: played))
      }
    }
    if let open, !seen.contains(open.id) {
      let kind = ListeningClassifier.opening(
        at: open.startedAt, previousStart: previous(open.track.songId, before: open.startedAt),
        rules: rules)
      let p = open.record(endedAt: open.lastAt, end: .kill, endPos: open.lastPos)
      derived.append(event(p, kind, position: p.startPos, at: p.startedAt, played: nil))
    }

    return (v1 + derived).enumerated()
      .sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }
      .map(\.element)
  }

  static func event(
    _ p: PlayRecord, _ kind: ListeningEvent.Kind, position: Double, at: Date, played: Double?
  ) -> ListeningEvent {
    ListeningEvent(
      songId: p.songId, albumId: p.albumId, artistId: p.artistId, storyId: p.storyId, event: kind,
      position: roundPosition(position), at: at, played: played.map(roundPosition),
      duration: p.duration, title: p.title, artist: p.artist, album: p.album)
  }
}

// MARK: - Reading snapshots

/// Decides when the reader's position becomes a `read` record: at most one per story
/// every `interval` seconds while scrolling, plus one when the reader is left with a
/// position not yet written. A note equal to the last written one writes nothing.
/// Not thread-safe (the app uses the main queue).
public final class ReadLogThrottle {
  public let interval: TimeInterval
  public var newID: () -> String

  private struct Snapshot: Equatable {
    var block: String
    var saved: Bool
  }
  private var current: [String: Snapshot] = [:]
  private var written: [String: (snapshot: Snapshot, at: Date)] = [:]

  public init(interval: TimeInterval = 30, newID: @escaping () -> String = { UUID().uuidString }) {
    self.interval = interval
    self.newID = newID
  }

  /// The reader shows `block` of `storyId` at `at`.
  public func note(storyId: String, block: String, saved: Bool, at: Date) -> ReadRecord? {
    let snap = Snapshot(block: block, saved: saved)
    current[storyId] = snap
    if let last = written[storyId] {
      if last.snapshot == snap { return nil }
      if at.timeIntervalSince(last.at) < interval { return nil }
    }
    return write(storyId, snap, at: at)
  }

  /// The reader of `storyId` went away: write the position if it was held back.
  public func leave(storyId: String, at: Date) -> ReadRecord? {
    guard let snap = current[storyId], written[storyId]?.snapshot != snap else { return nil }
    return write(storyId, snap, at: at)
  }

  private func write(_ storyId: String, _ snap: Snapshot, at: Date) -> ReadRecord {
    written[storyId] = (snap, at)
    return ReadRecord(id: newID(), storyId: storyId, block: snap.block, at: at, saved: snap.saved)
  }
}
