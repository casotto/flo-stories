import XCTest

@testable import StoriesKit

final class StoryOfflineTests: XCTestCase {
  private let inferno = OfflineAlbumEntry(albumKey: "a:robbiehelm/inferno", albumID: "al1", trackIDs: ["t1", "t2", "t3"])
  private let bitknot = OfflineAlbumEntry(albumKey: "a:x/bitknot", albumID: "al2", trackIDs: ["u1", "u2"])

  func testNotSavedWithoutEntry() {
    let s = StoryOfflineStatus.compute(entry: nil, downloadedTrackIDs: ["t1"])
    XCTAssertEqual(s.state, .notSaved)
    XCTAssertEqual(s.fraction, 0)
  }

  func testSavingCountsTracksAcrossAlbums() {
    let entry = OfflineStoryEntry(storyID: "s", savedAt: Date(), albums: [inferno, bitknot])
    let s = StoryOfflineStatus.compute(entry: entry, downloadedTrackIDs: ["t1", "t2", "t3", "u1", "other"])
    XCTAssertEqual(s.state, .saving)
    XCTAssertEqual(s.downloadedTracks, 4)
    XCTAssertEqual(s.totalTracks, 5)
    XCTAssertEqual(s.downloadedAlbums, 1)
    XCTAssertEqual(s.totalAlbums, 2)
    XCTAssertEqual(s.fraction, 0.8, accuracy: 1e-9)
  }

  func testSavedWhenEveryTrackIsDownloaded() {
    let entry = OfflineStoryEntry(storyID: "s", savedAt: Date(), albums: [inferno, bitknot])
    let s = StoryOfflineStatus.compute(entry: entry, downloadedTrackIDs: ["t1", "t2", "t3", "u1", "u2"])
    XCTAssertEqual(s.state, .saved)
    XCTAssertEqual(s.fraction, 1)
    XCTAssertEqual(s.downloadedAlbums, 2)
  }

  func testEmptyEntryIsNotSaved() {
    let entry = OfflineStoryEntry(storyID: "s", savedAt: Date(), albums: [])
    XCTAssertEqual(StoryOfflineStatus.compute(entry: entry, downloadedTrackIDs: []).state, .notSaved)
  }

  func testRecordReplacesAlbumInPlace() {
    var m = OfflineManifest()
    m.record(inferno, storyID: "s")
    m.record(bitknot, storyID: "s")
    let retagged = OfflineAlbumEntry(albumKey: inferno.albumKey, albumID: "al9", trackIDs: ["t9"])
    m.record(retagged, storyID: "s")
    XCTAssertEqual(m.entry(for: "s")?.albums.map(\.albumID), ["al9", "al2"])
  }

  func testAlbumIDForKeyPrefersMostRecentStory() {
    var m = OfflineManifest()
    m.record(inferno, storyID: "old", at: Date(timeIntervalSince1970: 0))
    m.record(
      OfflineAlbumEntry(albumKey: inferno.albumKey, albumID: "alNew", trackIDs: []), storyID: "new",
      at: Date(timeIntervalSince1970: 100))
    XCTAssertEqual(m.albumID(forKey: inferno.albumKey), "alNew")
    XCTAssertNil(m.albumID(forKey: "a:nobody/nothing"))
  }

  func testStoreRoundTripAndMissingFile() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = OfflineManifestStore(url: dir.appendingPathComponent("sub/manifest.json"))
    XCTAssertEqual(store.load(), OfflineManifest())
    var m = OfflineManifest()
    m.record(inferno, storyID: "s", at: Date(timeIntervalSince1970: 1_000_000))
    try store.save(m)
    XCTAssertEqual(store.load(), m)
    try? FileManager.default.removeItem(at: dir)
  }

  func testAlbumKeyMatchesBlockID() {
    let ref = StoryAlbumRef(artist: "Robbie Helm", title: "Inferno", location: "", bandcampURL: "", text: "")
    XCTAssertEqual(StoryBlock.album(ref).id, "a:robbiehelm/inferno")
  }
}
