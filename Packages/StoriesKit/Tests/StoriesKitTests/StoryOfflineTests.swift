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

  // MARK: S6 artists

  func testPreS6ManifestStillDecodes() throws {
    let json = """
      {
        "stories" : {
          "best" : {
            "albums" : [ { "albumID" : "al1", "albumKey" : "a:boc/inferno", "trackIDs" : [ "t1" ] } ],
            "savedAt" : "2026-12-12T10:00:00Z",
            "storyID" : "best"
          }
        }
      }
      """
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("manifest.json")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try Data(json.utf8).write(to: url)
    let m = OfflineManifestStore(url: url).load()
    let entry = try XCTUnwrap(m.entry(for: "best"))
    XCTAssertEqual(entry.albums.map(\.albumID), ["al1"])
    XCTAssertEqual(entry.artists, [])
    XCTAssertEqual(m.albumID(forKey: "a:boc/inferno"), "al1")
  }

  func testRecordArtistReplacesByIDAndRoundTrips() throws {
    var m = OfflineManifest()
    m.record(inferno, storyID: "s", at: Date(timeIntervalSince1970: 5))
    m.recordArtist(OfflineArtistEntry(artistID: "ar1", name: "BoC"), storyID: "s", at: Date(timeIntervalSince1970: 9))
    m.recordArtist(OfflineArtistEntry(artistID: "ar2", name: "Other"), storyID: "s")
    m.recordArtist(OfflineArtistEntry(artistID: "ar1", name: "Boards of Canada"), storyID: "s")
    m.recordArtist(OfflineArtistEntry(artistID: "ar1", name: "Boards of Canada"), storyID: "t", at: Date(timeIntervalSince1970: 7))
    XCTAssertEqual(m.entry(for: "s")?.artists.map(\.name), ["Boards of Canada", "Other"])
    XCTAssertEqual(m.entry(for: "s")?.savedAt, Date(timeIntervalSince1970: 5))
    XCTAssertEqual(m.allArtists.map(\.artistID), ["ar1", "ar2"])

    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = OfflineManifestStore(url: dir.appendingPathComponent("m.json"))
    try store.save(m)
    XCTAssertEqual(store.load(), m)
  }
}
