import Foundation

// MARK: - v2 records

/// How a play ended.
/// - `next` / `prev`: the user moved on with the transport buttons (app, lock screen, CarPlay).
/// - `end`: the song ran out (natural advance, gapless or crossfade, end of queue).
/// - `pick`: the user started something else (another album, a song in the queue).
/// - `stop`: playback stopped without a new song (queue cleared, radio started).
/// - `kill`: the app died while the play was open; written at the next launch.
public enum PlayEnd: String, Codable, Equatable {
  case next, prev, end, pick, stop, kill
}

/// Why a heard stretch closed.
public enum SegmentEnd: String, Codable, Equatable {
  case seek, pause, end, leave
}

/// One play of one song: written once, when the play ends (append-only log).
public struct PlayRecord: Codable, Equatable {
  public var t = "play"
  public var v = 2
  public var id: String
  public var songId: String
  public var title: String?
  public var artist: String?
  public var album: String?
  public var albumId: String?
  public var artistId: String?
  /// Seconds, when known.
  public var duration: Double?
  public var startedAt: Date
  public var endedAt: Date
  public var end: PlayEnd
  /// Seconds into the song where the play began and where it was left.
  public var startPos: Double
  public var endPos: Double
  public var storyId: String?
  /// The reader's top block in the story when the song became current.
  public var storyBlock: String?
  /// story | album | queue | shuffle | search | other (best effort).
  public var source: String?
  public var offline: Bool?
  /// headphones | speaker | car | airplay | bluetooth | other.
  public var route: String?
  public var device: String?
  public var app: String?

  public init(
    id: String, songId: String, title: String? = nil, artist: String? = nil, album: String? = nil,
    albumId: String? = nil, artistId: String? = nil, duration: Double? = nil, startedAt: Date,
    endedAt: Date, end: PlayEnd, startPos: Double, endPos: Double, storyId: String? = nil,
    storyBlock: String? = nil, source: String? = nil, offline: Bool? = nil, route: String? = nil,
    device: String? = nil, app: String? = nil
  ) {
    self.id = id
    self.songId = songId
    self.title = title
    self.artist = artist
    self.album = album
    self.albumId = albumId
    self.artistId = artistId
    self.duration = duration
    self.startedAt = startedAt
    self.endedAt = endedAt
    self.end = end
    self.startPos = startPos
    self.endPos = endPos
    self.storyId = storyId
    self.storyBlock = storyBlock
    self.source = source
    self.offline = offline
    self.route = route
    self.device = device
    self.app = app
  }
}

/// One contiguous stretch actually heard inside a play, `from`..`to` seconds into the song.
public struct SegmentRecord: Codable, Equatable {
  public var t = "seg"
  public var v = 2
  public var id: String
  public var play: String
  public var from: Double
  public var to: Double
  /// Wall clock when the stretch closed.
  public var at: Date
  public var why: SegmentEnd

  public init(id: String, play: String, from: Double, to: Double, at: Date, why: SegmentEnd) {
    self.id = id
    self.play = play
    self.from = from
    self.to = to
    self.at = at
    self.why = why
  }
}

/// A jump inside a play (user seek or a jump the player made). `to < from` = went back.
public struct SeekRecord: Codable, Equatable {
  public var t = "seek"
  public var v = 2
  public var id: String
  public var play: String
  public var from: Double
  public var to: Double
  public var at: Date

  public init(id: String, play: String, from: Double, to: Double, at: Date) {
    self.id = id
    self.play = play
    self.from = from
    self.to = to
    self.at = at
  }
}

/// A snapshot of where the reader is in a story.
public struct ReadRecord: Codable, Equatable {
  public var t = "read"
  public var v = 2
  public var id: String
  public var storyId: String
  /// `Story.blockIDs` entry of the top-most visible block.
  public var block: String
  public var at: Date
  /// The story is saved for offline.
  public var saved: Bool

  public init(id: String, storyId: String, block: String, at: Date, saved: Bool) {
    self.id = id
    self.storyId = storyId
    self.block = block
    self.at = at
    self.saved = saved
  }
}

/// One line of the listening log: a v1 event (old lines, no `t`) or a v2 record.
public enum ListeningRecord: Equatable {
  case v1(ListeningEvent)
  case play(PlayRecord)
  case seg(SegmentRecord)
  case seek(SeekRecord)
  case read(ReadRecord)

  public var id: String? {
    switch self {
    case .v1: return nil
    case .play(let r): return r.id
    case .seg(let r): return r.id
    case .seek(let r): return r.id
    case .read(let r): return r.id
    }
  }
}

extension ListeningRecord: Codable {
  private enum TypeKey: String, CodingKey { case t }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: TypeKey.self)
    switch try c.decodeIfPresent(String.self, forKey: .t) {
    case nil: self = .v1(try ListeningEvent(from: decoder))
    case "play": self = .play(try PlayRecord(from: decoder))
    case "seg": self = .seg(try SegmentRecord(from: decoder))
    case "seek": self = .seek(try SeekRecord(from: decoder))
    case "read": self = .read(try ReadRecord(from: decoder))
    case let other?:
      throw DecodingError.dataCorruptedError(
        forKey: .t, in: c, debugDescription: "unknown record type \(other)")
    }
  }

  public func encode(to encoder: Encoder) throws {
    switch self {
    case .v1(let e): try e.encode(to: encoder)
    case .play(let r): try r.encode(to: encoder)
    case .seg(let r): try r.encode(to: encoder)
    case .seek(let r): try r.encode(to: encoder)
    case .read(let r): try r.encode(to: encoder)
    }
  }
}

// MARK: - Dates

enum ListeningDates {
  /// `2026-12-14T08:12:03.120Z`. ISO8601DateFormatter is thread-safe.
  static let millis: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    f.timeZone = TimeZone(identifier: "UTC")
    return f
  }()

  static let plain: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f
  }()

  static func decode(_ decoder: Decoder) throws -> Date {
    let c = try decoder.singleValueContainer()
    let s = try c.decode(String.self)
    if let d = millis.date(from: s) ?? plain.date(from: s) { return d }
    throw DecodingError.dataCorruptedError(in: c, debugDescription: "bad date \(s)")
  }
}

/// Rounds seconds into a song to 0.1 s for the log.
func roundPosition(_ x: Double) -> Double { (x * 10).rounded() / 10 }
