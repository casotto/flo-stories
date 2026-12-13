import XCTest

@testable import StoriesKit

private struct TArtist: Codable, Equatable {
  let id: String
  let name: String
  let biography: String?
}

private struct TAlbum: Codable, Equatable {
  let id: String
  let name: String
  let albumArtist: String
  var local = false
}

final class OfflineArtistCacheTests: XCTestCase {
  private var dir: URL!

  override func setUp() {
    dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  }

  override func tearDown() {
    try? FileManager.default.removeItem(at: dir)
  }

  private let boc = TArtist(id: "ar/1", name: "Boards of Canada", biography: "Scottish duo")
  private let inferno = TAlbum(id: "al1", name: "Inferno", albumArtist: "Boards of Canada")
  private let music = TAlbum(id: "al2", name: "Music Has the Right to Children", albumArtist: "Boards of Canada")
  private let geo = TAlbum(id: "al3", name: "Geogaddi", albumArtist: "Boards of Canada")

  // MARK: cache

  func testSaveLoadByIDAndName() throws {
    let cache = OfflineArtistCache<TArtist, TAlbum>(directory: dir)
    XCTAssertNil(cache.load(artistID: boc.id))
    try cache.save(.init(artistID: boc.id, name: boc.name, artist: boc, albums: [inferno, music]))

    let byID = try XCTUnwrap(cache.load(artistID: "ar/1"))
    XCTAssertEqual(byID.artist, boc)
    XCTAssertEqual(byID.albums, [inferno, music])

    XCTAssertEqual(cache.load(named: "boards of canada")?.artistID, "ar/1")
    XCTAssertEqual(cache.load(named: "Boards Of Cánada")?.artistID, "ar/1")
    XCTAssertNil(cache.load(named: "Autechre"))
    XCTAssertNil(cache.load(named: ""))
    XCTAssertNil(cache.load(artistID: ""))
  }

  func testSaveReplacesAndNameLookupPrefersNewest() throws {
    let cache = OfflineArtistCache<TArtist, TAlbum>(directory: dir)
    try cache.save(.init(artistID: "a", name: "BoC", cachedAt: Date(timeIntervalSince1970: 0), artist: nil, albums: [inferno]))
    try cache.save(.init(artistID: "a", name: "BoC", cachedAt: Date(timeIntervalSince1970: 10), artist: nil, albums: [inferno, geo]))
    try cache.save(.init(artistID: "b", name: "boc", cachedAt: Date(timeIntervalSince1970: 20), artist: nil, albums: []))
    XCTAssertEqual(cache.load(artistID: "a")?.albums.count, 2)
    XCTAssertEqual(cache.all().count, 2)
    XCTAssertEqual(cache.load(named: "BOC")?.artistID, "b")
  }

  // MARK: merge

  private func merge(cached: [TAlbum], downloaded: [TAlbum], artist: String = "Boards of Canada")
    -> [OfflineArtistAlbum<TAlbum>]
  {
    OfflineArtistAlbums.merge(
      cached: cached, downloaded: downloaded, artistName: artist,
      id: \.id, title: \.name, artistNames: { [$0.albumArtist] })
  }

  func testMarksDownloadedByIDKeepsOrderAndUsesLocalCopy() {
    var localInferno = inferno
    localInferno.local = true
    let rows = merge(cached: [music, inferno, geo], downloaded: [localInferno])
    XCTAssertEqual(rows.map(\.album.id), ["al2", "al1", "al3"])
    XCTAssertEqual(rows.map(\.isDownloaded), [false, true, false])
    XCTAssertTrue(rows[1].album.local)
  }

  func testMatchesRetaggedAlbumByTitle() {
    let retagged = TAlbum(id: "al1-new", name: "inferno", albumArtist: "Boards of Canada", local: true)
    let rows = merge(cached: [music, inferno], downloaded: [retagged])
    XCTAssertEqual(rows.map(\.isDownloaded), [false, true])
    XCTAssertEqual(rows[1].album.id, "al1-new")
    XCTAssertEqual(rows.count, 2)
  }

  func testIgnoresOtherArtistsDownloadsAndAppendsUncachedOnes() {
    let other = TAlbum(id: "x", name: "Inferno", albumArtist: "Robbie Helm")
    let extra = TAlbum(id: "al9", name: "Tomorrow's Harvest", albumArtist: "Boards of Canada")
    let rows = merge(cached: [music, inferno], downloaded: [other, extra])
    XCTAssertEqual(rows.map(\.album.id), ["al2", "al1", "al9"])
    XCTAssertEqual(rows.map(\.isDownloaded), [false, false, true])
  }

  func testNoCacheShowsOnlyDownloaded() {
    let rows = merge(cached: [], downloaded: [inferno])
    XCTAssertEqual(rows.map(\.album.id), ["al1"])
    XCTAssertEqual(rows.map(\.isDownloaded), [true])
  }
}
