import Foundation

/// Where the reader was in one story: the top-most visible block, plus the nearest
/// album block at or before it. Album ids survive edits to the story's text, paragraph
/// ids do not, so the album is the fallback when the story changed under us.
public struct ReadingPosition: Codable, Hashable {
  /// `Story.blockIDs` entry of the top-most visible block.
  public var blockID: String
  /// The last album block at or before `blockID` (itself when it is an album). Nil
  /// when no album comes before it.
  public var albumBlockID: String?
  public var savedAt: Date

  public init(blockID: String, albumBlockID: String?, savedAt: Date = Date()) {
    self.blockID = blockID
    self.albumBlockID = albumBlockID
    self.savedAt = savedAt
  }

  /// The position for `blockID` in `story`, with its album anchor. Nil when the id is
  /// not a block of the story.
  public init?(blockID: String, in story: Story, savedAt: Date = Date()) {
    guard let index = story.blockIDs.firstIndex(of: blockID) else { return nil }
    var album: String?
    for i in stride(from: index, through: 0, by: -1) {
      if case .album = story.blocks[i] {
        album = story.blockIDs[i]
        break
      }
    }
    self.init(blockID: blockID, albumBlockID: album, savedAt: savedAt)
  }

  /// The block to scroll to when the story opens: the saved block if it still exists;
  /// else the saved album anchor if that still exists; else nil (the top).
  public func target(in story: Story) -> String? {
    let ids = Set(story.blockIDs)
    if ids.contains(blockID) { return blockID }
    if let albumBlockID, ids.contains(albumBlockID) { return albumBlockID }
    return nil
  }

  /// The top-most visible block from block frames in the scroll view's coordinate space
  /// (`minY`, `maxY`, top of the viewport at `viewportTop`), in story order: the first
  /// block whose bottom is below the viewport top by more than `margin` points. Nil when
  /// no block is given or all are above the viewport.
  public static func topVisibleBlock(
    frames: [(id: String, minY: Double, maxY: Double)], viewportTop: Double = 0,
    margin: Double = 8
  ) -> String? {
    frames.first(where: { $0.maxY > viewportTop + margin })?.id
  }
}

/// Reading positions of all stories, as one small JSON file
/// (`Application Support/StoriesKit/reading-positions.json`). Not thread-safe: use it
/// from one queue (the app uses the main queue).
public final class ReadingPositionStore {
  public let url: URL
  public private(set) var positions: [String: ReadingPosition]

  public init(url: URL) {
    self.url = url
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    if let data = try? Data(contentsOf: url),
      let decoded = try? decoder.decode([String: ReadingPosition].self, from: data)
    {
      positions = decoded
    } else {
      positions = [:]
    }
  }

  public static func defaultURL() -> URL {
    let base =
      FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? FileManager.default.temporaryDirectory
    return base.appendingPathComponent("StoriesKit", isDirectory: true)
      .appendingPathComponent("reading-positions.json")
  }

  public func position(forStory storyID: String) -> ReadingPosition? { positions[storyID] }

  /// Where to scroll when `story` opens (see `ReadingPosition.target(in:)`).
  public func target(for story: Story) -> String? { positions[story.id]?.target(in: story) }

  /// Records the position in memory. Returns false when nothing changed (same block).
  @discardableResult
  public func set(_ position: ReadingPosition, forStory storyID: String) -> Bool {
    if let old = positions[storyID], old.blockID == position.blockID,
      old.albumBlockID == position.albumBlockID
    {
      return false
    }
    positions[storyID] = position
    return true
  }

  public func remove(storyID: String) { positions[storyID] = nil }

  /// Writes all positions atomically, creating the folder when needed.
  public func save() throws {
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.sortedKeys]
    try encoder.encode(positions).write(to: url, options: .atomic)
  }
}
