import XCTest

@testable import StoriesKit

final class ListeningStatsTests: XCTestCase {
  let now = Date(timeIntervalSince1970: 1_800_000_000)

  func ev(
    _ kind: ListeningEvent.Kind, song: String = "s1", title: String = "Song", artist: String = "Artist",
    album: String = "Album", story: String? = nil, daysAgo: Double = 1, played: Double? = nil,
    albumId: String = "al1"
  ) -> ListeningEvent {
    ListeningEvent(
      songId: song, albumId: albumId, artistId: "ar1", storyId: story, event: kind, position: 0,
      at: now.addingTimeInterval(-daysAgo * 86_400), played: played, duration: 200, title: title,
      artist: artist, album: album)
  }

  func testEmptyLog() {
    let s = ListeningSummary.build([], now: now)
    XCTAssertTrue(s.isEmpty)
    XCTAssertEqual(s.albums, [])
    XCTAssertEqual(s.mostRepeated, [])
    XCTAssertEqual(s.completed, [])
    XCTAssertEqual(s.skipped, [])
    XCTAssertEqual(s.stories, [])
    XCTAssertEqual(s.artists, [])
  }

  func testCounts() {
    let events = [
      ev(.start, daysAgo: 3), ev(.complete, daysAgo: 3, played: 200),
      ev(.repeat, daysAgo: 2.9), ev(.complete, daysAgo: 2.9, played: 190),
      ev(.start, song: "s2", title: "Other", daysAgo: 1), ev(.skip, song: "s2", title: "Other", daysAgo: 1, played: 10),
    ]
    let s = ListeningSummary.build(events, now: now)
    XCTAssertEqual(s.albums.count, 1)
    let a = s.albums[0].tally
    XCTAssertEqual(a.plays, 3)
    XCTAssertEqual(a.starts, 2)
    XCTAssertEqual(a.repeats, 1)
    XCTAssertEqual(a.completes, 2)
    XCTAssertEqual(a.skips, 1)
    XCTAssertEqual(a.heard, 400)
    XCTAssertEqual(a.lastPlayed, now.addingTimeInterval(-86_400))
    XCTAssertEqual(s.songs.count, 2)
    XCTAssertEqual(s.songs[0].title, "Song")
    XCTAssertEqual(s.songs[0].tally.plays, 2)
    XCTAssertEqual(s.albums[0].topSong?.title, "Song")
    XCTAssertEqual(s.artists.map(\.artist), ["Artist"])
    XCTAssertEqual(s.artists[0].tally.plays, 3)
  }

  func testScoreFormula() {
    var t = ListeningTally()
    t.starts = 2; t.repeats = 1; t.completes = 2; t.skips = 1
    // plays 3 + 2·1 + 2·2 − 3·1
    XCTAssertEqual(t.score, 6)
  }

  func testRankingAndSections() {
    let events = [
      // Loved: played, heard through, repeated.
      ev(.start, song: "a1", artist: "Loved", album: "A"), ev(.complete, song: "a1", artist: "Loved", album: "A"),
      ev(.repeat, song: "a1", artist: "Loved", album: "A"), ev(.complete, song: "a1", artist: "Loved", album: "A"),
      // Completed once.
      ev(.start, song: "b1", artist: "Fine", album: "B"), ev(.complete, song: "b1", artist: "Fine", album: "B"),
      // Skipped twice.
      ev(.start, song: "c1", artist: "Nope", album: "C"), ev(.skip, song: "c1", artist: "Nope", album: "C"),
      ev(.start, song: "c2", artist: "Nope", album: "C"), ev(.skip, song: "c2", artist: "Nope", album: "C"),
      // Played, left late: no closing event.
      ev(.start, song: "d1", artist: "Meh", album: "D"),
    ]
    let s = ListeningSummary.build(events, now: now)
    XCTAssertEqual(s.albums.map(\.album), ["A", "B", "D", "C"])
    XCTAssertEqual(s.loved.map(\.album), ["A", "B", "D"])
    XCTAssertEqual(s.mostRepeated.map(\.album), ["A"])
    XCTAssertEqual(s.completed.map(\.album), ["A", "B"])
    XCTAssertEqual(s.skipped.map(\.album), ["C"])
    XCTAssertEqual(s.artists.first?.artist, "Loved")
    XCTAssertEqual(s.artists.last?.artist, "Nope")
  }

  func testSkippedLeavesOutAlbumsMostlyHeardThrough() {
    let events = [
      ev(.start, song: "1"), ev(.complete, song: "1"),
      ev(.start, song: "2"), ev(.complete, song: "2"),
      ev(.start, song: "3"), ev(.skip, song: "3"),
    ]
    XCTAssertEqual(ListeningSummary.build(events, now: now).skipped, [])
  }

  func testWindows() {
    let events = [
      ev(.start, album: "Recent", daysAgo: 2),
      ev(.start, album: "ThisMonth", daysAgo: 20),
      ev(.start, album: "Old", daysAgo: 90),
    ]
    func albums(_ w: ListeningWindow) -> Set<String> {
      Set(ListeningSummary.build(events, window: w, now: now).albums.map(\.album))
    }
    XCTAssertEqual(albums(.week), ["Recent"])
    XCTAssertEqual(albums(.month), ["Recent", "ThisMonth"])
    XCTAssertEqual(albums(.all), ["Recent", "ThisMonth", "Old"])
    XCTAssertTrue(ListeningSummary.build(events, window: .week, now: now.addingTimeInterval(86_400 * 365)).isEmpty)
  }

  func testNameFoldingGroupsRetaggedAlbums() {
    // Same album before and after a re-tag: new ids, different case and accents.
    let events = [
      ev(.start, song: "old-1", title: "Cóndor", artist: "Hermanos Gutierrez", album: "Los Ojos del Condor",
         daysAgo: 5, albumId: "old"),
      ev(.start, song: "new-1", title: "Condor", artist: "Hermanos Gutiérrez", album: "Los Ojos Del Cóndor",
         daysAgo: 1, albumId: "new"),
    ]
    let s = ListeningSummary.build(events, now: now)
    XCTAssertEqual(s.albums.count, 1)
    XCTAssertEqual(s.albums[0].tally.plays, 2)
    // Names and id from the latest event.
    XCTAssertEqual(s.albums[0].album, "Los Ojos Del Cóndor")
    XCTAssertEqual(s.albums[0].artist, "Hermanos Gutiérrez")
    XCTAssertEqual(s.albums[0].lastAlbumId, "new")
    XCTAssertEqual(s.songs.count, 1)
    XCTAssertEqual(s.songs[0].tally.plays, 2)
    XCTAssertEqual(s.artists.count, 1)
  }

  func testEventsWithoutNamesFallBackToIds() {
    var a = ev(.start, albumId: "x"); a.artist = nil; a.album = nil; a.title = nil
    var b = ev(.start, albumId: "y"); b.artist = nil; b.album = nil; b.title = nil; b.songId = "s9"
    let s = ListeningSummary.build([a, b], now: now)
    XCTAssertEqual(Set(s.albums.map(\.id)), ["id:x", "id:y"])
  }

  func testGroupingByStory() {
    let events = [
      ev(.start, song: "a", album: "A", story: "best", daysAgo: 3),
      ev(.complete, song: "a", album: "A", story: "best", daysAgo: 3),
      ev(.start, song: "b", album: "B", story: "best", daysAgo: 3),
      ev(.skip, song: "b", album: "B", story: "best", daysAgo: 3),
      ev(.start, song: "c", album: "C", story: "jazz", daysAgo: 1),
      // Album A again, outside any story: counts for A overall, not for the story.
      ev(.start, song: "a", album: "A", story: nil, daysAgo: 0.5),
    ]
    let s = ListeningSummary.build(events, now: now)
    XCTAssertEqual(s.stories.map(\.id), ["jazz", "best"])  // most recent first
    let best = s.stories[1]
    XCTAssertEqual(best.albums.map(\.album), ["A", "B"])
    XCTAssertEqual(best.albums[0].tally.plays, 1)
    XCTAssertEqual(best.tally.plays, 2)
    XCTAssertEqual(s.albums.first { $0.album == "A" }?.tally.plays, 2)
    XCTAssertEqual(s.albums.first { $0.album == "A" }?.storyIds, ["best"])
  }

  func testSeedIsRealistic() {
    let specs = (0..<6).map {
      ListeningSeed.AlbumSpec(artist: "Artist \($0)", album: "Album \($0)", tracks: ["One", "Two", "Three", "Four"])
    }
    let events = ListeningSeed.events(albums: specs, storyId: "best", now: now)
    XCTAssertFalse(events.isEmpty)
    XCTAssertTrue(events.allSatisfy { $0.at <= now })
    let s = ListeningSummary.build(events, now: now)
    XCTAssertEqual(s.mostRepeated.first?.album, "Album 0")
    XCTAssertTrue(s.skipped.map(\.album).contains("Album 4"))
    XCTAssertTrue(s.skipped.map(\.album).contains("Album 5"))
    XCTAssertEqual(s.stories.map(\.id), ["best"])
    XCTAssertFalse(ListeningSummary.build(events, window: .week, now: now).isEmpty)
    // Round-trips through the log's own format.
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let log = ListeningLog(fileURL: dir.appendingPathComponent("seed.jsonl"))
    log.append(events)
    log.flush()
    XCTAssertEqual(log.readAll().count, events.count)
    try? FileManager.default.removeItem(at: dir)
  }
}
