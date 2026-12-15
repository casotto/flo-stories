import Foundation

@testable import StoriesKit

/// The v1 tracker as it was before the v2 log (commit 4be9344), kept as the reference
/// the derived events are checked against. Test-only.
final class V1ListeningTracker {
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
