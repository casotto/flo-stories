import Foundation

public struct Story: Identifiable, Hashable {
  public let id: String
  public let title: String
  public let dek: String
  /// Front matter `date` (yyyy-MM-dd, midnight UTC). Nil when absent or unreadable.
  public let date: Date?
  /// Front matter `links`: free strings, usually URLs or `story:<id>`.
  public let links: [String]
  public let blocks: [StoryBlock]
  /// One id per block, same order as `blocks`, unique within the story.
  /// See `StoryBlock.id` for how ids are built.
  public let blockIDs: [String]

  public init(
    id: String, title: String, dek: String, date: Date? = nil, links: [String] = [],
    blocks: [StoryBlock]
  ) {
    self.id = id
    self.title = title
    self.dek = dek
    self.date = date
    self.links = links
    self.blocks = blocks
    self.blockIDs = Self.uniqueIDs(for: blocks)
  }

  /// Blocks paired with their unique id. Use this (not `blocks`) for `ForEach`,
  /// scroll targets and saved reading positions.
  public var identifiedBlocks: [IdentifiedStoryBlock] {
    zip(blockIDs, blocks).map { IdentifiedStoryBlock(id: $0, block: $1) }
  }

  /// Ids of stories this one points to: `story:` entries in front matter `links`,
  /// then `[text](story:<id>)` links in paragraphs and album text, first occurrence order.
  public var linkedStoryIDs: [String] {
    var ids: [String] = []
    for link in links where link.hasPrefix(StoryText.scheme) {
      ids.append(String(link.dropFirst(StoryText.scheme.count)))
    }
    for block in blocks {
      switch block {
      case .paragraph(let s): ids += StoryText.storyLinks(in: s).map(\.storyID)
      case .album(let ref): ids += StoryText.storyLinks(in: ref.text).map(\.storyID)
      case .heading, .track: break
      }
    }
    var seen = Set<String>()
    return ids.filter { !$0.isEmpty && seen.insert($0).inserted }
  }

  /// The first occurrence of a block keeps `block.id`; a later verbatim duplicate
  /// (same heading twice, same album embedded twice) gets `#2`, `#3`, ...
  static func uniqueIDs(for blocks: [StoryBlock]) -> [String] {
    var counts: [String: Int] = [:]
    return blocks.map { block in
      let base = block.id
      let n = (counts[base] ?? 0) + 1
      counts[base] = n
      return n == 1 ? base : base + "#\(n)"
    }
  }
}

public struct IdentifiedStoryBlock: Identifiable, Hashable {
  public let id: String
  public let block: StoryBlock
}

public enum StoryBlock: Identifiable, Hashable {
  case heading(String)
  /// Inline Markdown source of one paragraph (soft line breaks joined with a space).
  case paragraph(String)
  case album(StoryAlbumRef)
  case track(StoryTrackRef)

  /// Content-based and deterministic across launches and devices, so a saved
  /// reading position survives edits elsewhere in the story:
  /// - album `a:<folded artist>/<folded title>` and track
  ///   `t:<folded artist>/<folded album>/<folded title>`: readable, and not changed by
  ///   editing the album's text or location;
  /// - heading `h:<hash>` and paragraph `p:<hash>`: FNV-1a 64 of the full text (not a
  ///   prefix), so two paragraphs that start alike do not collide. Editing the text
  ///   changes the id.
  /// Only verbatim duplicates share an id; `Story.blockIDs` makes those unique.
  public var id: String {
    switch self {
    case .heading(let s): return "h:" + StoryHash.fnv1a64Hex(s)
    case .paragraph(let s): return "p:" + StoryHash.fnv1a64Hex(s)
    case .album(let ref):
      return "a:" + StoryResolver.fold(ref.artist) + "/" + StoryResolver.fold(ref.title)
    case .track(let ref):
      return "t:" + StoryResolver.fold(ref.artist) + "/" + StoryResolver.fold(ref.album) + "/"
        + StoryResolver.fold(ref.title)
    }
  }
}

public struct StoryAlbumRef: Hashable {
  public let artist: String
  public let title: String
  public let location: String
  public let bandcampURL: String
  /// Inline Markdown; paragraphs separated by a blank line ("\n\n").
  public let text: String

  public init(artist: String, title: String, location: String, bandcampURL: String, text: String) {
    self.artist = artist
    self.title = title
    self.location = location
    self.bandcampURL = bandcampURL
    self.text = text
  }
}

public struct StoryTrackRef: Hashable {
  public let artist: String
  public let album: String
  public let title: String

  public init(artist: String, album: String, title: String) {
    self.artist = artist
    self.album = album
    self.title = title
  }
}

enum StoryHash {
  /// FNV-1a 64-bit over UTF-8, as 16 lowercase hex digits. Swift's `Hasher` is
  /// seeded per process, so it cannot be used for ids that are saved.
  static func fnv1a64Hex(_ s: String) -> String {
    var h: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in s.utf8 {
      h ^= UInt64(byte)
      h = h &* 0x0000_0100_0000_01b3
    }
    let hex = String(h, radix: 16)
    return String(repeating: "0", count: 16 - hex.count) + hex
  }
}
