import XCTest

@testable import StoriesKit

final class ReadingPositionTests: XCTestCase {
  private func album(_ artist: String, _ title: String, text: String = "") -> StoryBlock {
    .album(StoryAlbumRef(artist: artist, title: title, location: "", bandcampURL: "", text: text))
  }

  private func story(_ blocks: [StoryBlock]) -> Story {
    Story(id: "s", title: "T", dek: "D", blocks: blocks)
  }

  private lazy var original = story([
    .paragraph("Intro"),
    album("Robbie Helm", "Inferno"),
    .paragraph("After inferno, first"),
    .paragraph("After inferno, second"),
    album("X", "Bitknot"),
    .paragraph("Last"),
  ])

  private func tempURL() -> URL {
    FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
      .appendingPathComponent("reading-positions.json")
  }

  // MARK: Anchor

  func testParagraphAnchorsToPrecedingAlbum() throws {
    let id = original.blockIDs[3]
    let p = try XCTUnwrap(ReadingPosition(blockID: id, in: original))
    XCTAssertEqual(p.blockID, id)
    XCTAssertEqual(p.albumBlockID, "a:robbiehelm/inferno")
  }

  func testAlbumAnchorsToItself() throws {
    let p = try XCTUnwrap(ReadingPosition(blockID: "a:x/bitknot", in: original))
    XCTAssertEqual(p.albumBlockID, "a:x/bitknot")
  }

  func testBlockBeforeAnyAlbumHasNoAnchor() throws {
    let p = try XCTUnwrap(ReadingPosition(blockID: original.blockIDs[0], in: original))
    XCTAssertNil(p.albumBlockID)
  }

  func testUnknownBlockGivesNoPosition() {
    XCTAssertNil(ReadingPosition(blockID: "p:nope", in: original))
  }

  // MARK: Fallback rule

  func testTargetIsSavedBlockWhenItStillExists() throws {
    let p = try XCTUnwrap(ReadingPosition(blockID: original.blockIDs[3], in: original))
    XCTAssertEqual(p.target(in: original), original.blockIDs[3])
  }

  func testEditedParagraphFallsBackToNearestAlbumBefore() throws {
    let p = try XCTUnwrap(ReadingPosition(blockID: original.blockIDs[3], in: original))
    let edited = story([
      .paragraph("Intro"),
      album("Robbie Helm", "Inferno", text: "New album text"),
      .paragraph("After inferno, first"),
      .paragraph("After inferno, second (edited)"),
      album("X", "Bitknot"),
      .paragraph("Last"),
    ])
    XCTAssertEqual(p.target(in: edited), "a:robbiehelm/inferno")
  }

  func testFallsBackToTopWhenAlbumAlsoRemoved() throws {
    let p = try XCTUnwrap(ReadingPosition(blockID: original.blockIDs[3], in: original))
    let edited = story([.paragraph("Intro"), .paragraph("Other"), album("X", "Bitknot")])
    XCTAssertNil(p.target(in: edited))
  }

  func testFallsBackToTopWhenNoAlbumBefore() throws {
    let p = try XCTUnwrap(ReadingPosition(blockID: original.blockIDs[0], in: original))
    let edited = story([.paragraph("Intro, edited"), album("Robbie Helm", "Inferno")])
    XCTAssertNil(p.target(in: edited))
  }

  func testDuplicateBlockIdsKeepTheirSuffix() throws {
    let s = story([.paragraph("Same"), album("A", "B"), .paragraph("Same")])
    XCTAssertEqual(s.blockIDs[2], s.blockIDs[0] + "#2")
    let p = try XCTUnwrap(ReadingPosition(blockID: s.blockIDs[2], in: s))
    XCTAssertEqual(p.albumBlockID, "a:a/b")
    XCTAssertEqual(p.target(in: s), s.blockIDs[2])
  }

  // MARK: Top visible block

  func testTopVisibleIsFirstBlockReachingBelowViewportTop() {
    let frames: [(id: String, minY: Double, maxY: Double)] = [
      ("a", -500, -300), ("b", -300, 4), ("c", 4, 200), ("d", 200, 600),
    ]
    XCTAssertEqual(ReadingPosition.topVisibleBlock(frames: frames), "c")
    XCTAssertEqual(ReadingPosition.topVisibleBlock(frames: frames, margin: 0), "b")
    XCTAssertEqual(ReadingPosition.topVisibleBlock(frames: frames, viewportTop: 250), "d")
  }

  func testTopVisibleNilWhenEverythingIsAbove() {
    XCTAssertNil(ReadingPosition.topVisibleBlock(frames: [("a", -100, -50)]))
    XCTAssertNil(ReadingPosition.topVisibleBlock(frames: []))
  }

  // MARK: Store

  func testStorePersistsAcrossInstances() throws {
    let url = tempURL()
    let store = ReadingPositionStore(url: url)
    XCTAssertNil(store.target(for: original))
    let p = try XCTUnwrap(ReadingPosition(blockID: original.blockIDs[3], in: original))
    XCTAssertTrue(store.set(p, forStory: "s"))
    try store.save()

    let reopened = ReadingPositionStore(url: url)
    XCTAssertEqual(reopened.position(forStory: "s")?.blockID, original.blockIDs[3])
    XCTAssertEqual(reopened.position(forStory: "s")?.albumBlockID, "a:robbiehelm/inferno")
    XCTAssertEqual(reopened.target(for: original), original.blockIDs[3])
  }

  func testSetSameBlockReportsNoChange() throws {
    let store = ReadingPositionStore(url: tempURL())
    let p = try XCTUnwrap(ReadingPosition(blockID: "a:x/bitknot", in: original))
    XCTAssertTrue(store.set(p, forStory: "s"))
    XCTAssertFalse(store.set(ReadingPosition(blockID: "a:x/bitknot", in: original)!, forStory: "s"))
    let other = try XCTUnwrap(ReadingPosition(blockID: original.blockIDs[5], in: original))
    XCTAssertTrue(store.set(other, forStory: "s"))
  }

  func testStoriesAreIndependentAndRemovable() throws {
    let url = tempURL()
    let store = ReadingPositionStore(url: url)
    store.set(ReadingPosition(blockID: "x", albumBlockID: nil), forStory: "one")
    store.set(ReadingPosition(blockID: "y", albumBlockID: "a:z"), forStory: "two")
    store.remove(storyID: "one")
    try store.save()
    let reopened = ReadingPositionStore(url: url)
    XCTAssertNil(reopened.position(forStory: "one"))
    XCTAssertEqual(reopened.position(forStory: "two")?.blockID, "y")
  }

  func testUnreadableFileStartsEmpty() throws {
    let url = tempURL()
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("not json".utf8).write(to: url)
    XCTAssertTrue(ReadingPositionStore(url: url).positions.isEmpty)
  }
}
