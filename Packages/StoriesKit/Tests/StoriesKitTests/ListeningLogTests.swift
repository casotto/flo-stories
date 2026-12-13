import XCTest

@testable import StoriesKit

final class ListeningClassifierTests: XCTestCase {
  func testSkipByTime() {
    // 20 s of a 40 s song is 50 %, but under 30 s.
    XCTAssertEqual(ListeningClassifier.closing(played: 20, duration: 40, finalPosition: 20), .skip)
  }

  func testSkipByPercent() {
    // 100 s heard of a 300 s song: over 30 s, under 50 %.
    XCTAssertEqual(ListeningClassifier.closing(played: 100, duration: 300, finalPosition: 100), .skip)
  }

  func testCompleteAtEnd() {
    XCTAssertEqual(
      ListeningClassifier.closing(played: 239, duration: 240, finalPosition: 239.6), .complete)
  }

  func testShortSongPlayedThroughIsComplete() {
    // A 20 s interlude can never reach 30 s heard; playing it out is still complete.
    XCTAssertEqual(ListeningClassifier.closing(played: 19, duration: 20, finalPosition: 20), .complete)
  }

  func testSeekToEndIsSkip() {
    XCTAssertEqual(ListeningClassifier.closing(played: 8, duration: 240, finalPosition: 240), .skip)
  }

  func testLeftLateButBeforeEndHasNoClosingEvent() {
    XCTAssertNil(ListeningClassifier.closing(played: 180, duration: 240, finalPosition: 180))
  }

  func testUnknownDuration() {
    XCTAssertEqual(ListeningClassifier.closing(played: 10, duration: 0, finalPosition: 10), .skip)
    XCTAssertNil(ListeningClassifier.closing(played: 60, duration: .nan, finalPosition: 60))
  }

  func testRepeatWindow() {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    XCTAssertEqual(ListeningClassifier.opening(at: t0, previousStart: nil), .start)
    XCTAssertEqual(
      ListeningClassifier.opening(at: t0.addingTimeInterval(23 * 3600), previousStart: t0), .repeat)
    XCTAssertEqual(
      ListeningClassifier.opening(at: t0.addingTimeInterval(25 * 3600), previousStart: t0), .start)
  }
}

final class ListeningTrackerTests: XCTestCase {
  let t0 = Date(timeIntervalSince1970: 1_800_000_000)
  func song(_ id: String, _ duration: Double = 200) -> ListeningTrack {
    ListeningTrack(songId: id, albumId: "al", artistId: "ar", duration: duration, title: id)
  }

  /// Plays `seconds` one-second ticks from `from`, returning emitted events.
  @discardableResult
  func play(
    _ tracker: ListeningTracker, from: Double, seconds: Int, playing: Bool = true,
    clock: inout Date
  ) -> [ListeningEvent] {
    var events: [ListeningEvent] = []
    for i in 0...seconds {
      events += tracker.tick(
        position: from + (playing ? Double(i) : 0), isPlaying: playing, at: clock)
      clock += 1
    }
    return events
  }

  func testStartThenSkipByTime() {
    let tracker = ListeningTracker()
    var clock = t0
    XCTAssertEqual(tracker.setTrack(song("a"), storyId: "s1", finalPosition: nil, at: clock), [])
    let opened = play(tracker, from: 0, seconds: 10, clock: &clock)
    XCTAssertEqual(opened.map(\.event), [.start])
    XCTAssertEqual(opened.first?.storyId, "s1")
    let closed = tracker.setTrack(song("b"), storyId: "s1", finalPosition: 10, at: clock)
    XCTAssertEqual(closed.map(\.event), [.skip])
    XCTAssertEqual(closed.first?.songId, "a")
    XCTAssertEqual(closed.first?.played, 10)
  }

  func testSkipByPercentAfterLongListen() {
    let tracker = ListeningTracker()
    var clock = t0
    _ = tracker.setTrack(song("a", 400), storyId: nil, finalPosition: nil, at: clock)
    play(tracker, from: 0, seconds: 120, clock: &clock)
    XCTAssertEqual(
      tracker.setTrack(song("b"), storyId: nil, finalPosition: 120, at: clock).map(\.event), [.skip])
  }

  func testNaturalGaplessAdvanceIsComplete() {
    // The last tick lands up to a second before the end; the outgoing item's own
    // time at the switch is the end.
    let tracker = ListeningTracker()
    var clock = t0
    _ = tracker.setTrack(song("a", 200), storyId: "s", finalPosition: nil, at: clock)
    play(tracker, from: 0, seconds: 199, clock: &clock)
    let closed = tracker.setTrack(song("b"), storyId: "s", finalPosition: 200, at: clock)
    XCTAssertEqual(closed.map(\.event), [.complete])
    XCTAssertEqual(closed.first?.played, 200)
    // The next song opens on its first playing tick, with no gap in between.
    XCTAssertEqual(tracker.tick(position: 0, isPlaying: true, at: clock).map(\.event), [.start])
  }

  func testCrossfadeAdvanceIsComplete() {
    // With crossfade the outgoing song is promoted away at its end while the
    // incoming one has been audible for a few seconds.
    let tracker = ListeningTracker()
    var clock = t0
    _ = tracker.setTrack(song("a", 100), storyId: nil, finalPosition: nil, at: clock)
    play(tracker, from: 0, seconds: 98, clock: &clock)
    XCTAssertEqual(
      tracker.setTrack(song("b"), storyId: nil, finalPosition: 99.8, at: clock).map(\.event),
      [.complete])
  }

  func testPauseDoesNotCount() {
    let tracker = ListeningTracker()
    var clock = t0
    _ = tracker.setTrack(song("a", 200), storyId: nil, finalPosition: nil, at: clock)
    play(tracker, from: 0, seconds: 20, clock: &clock)
    // Paused at 20 s for an hour of wall clock.
    play(tracker, from: 20, seconds: 3600, playing: false, clock: &clock)
    XCTAssertEqual(tracker.playedSeconds, 20)
    play(tracker, from: 20, seconds: 5, clock: &clock)
    XCTAssertEqual(tracker.playedSeconds, 25)
    XCTAssertEqual(
      tracker.setTrack(song("b"), storyId: nil, finalPosition: 25, at: clock).map(\.event), [.skip])
  }

  func testSeekIsNotListening() {
    let tracker = ListeningTracker()
    var clock = t0
    _ = tracker.setTrack(song("a", 200), storyId: nil, finalPosition: nil, at: clock)
    play(tracker, from: 0, seconds: 5, clock: &clock)
    // Explicit seek, then a jump the player made on its own (> maxTickStep).
    tracker.seek(to: 150)
    play(tracker, from: 150, seconds: 5, clock: &clock)
    _ = tracker.tick(position: 190, isPlaying: true, at: clock)
    play(tracker, from: 190, seconds: 10, clock: &clock)
    XCTAssertEqual(tracker.playedSeconds, 20)
    // Reaches the end, but only 20 s heard: skip.
    XCTAssertEqual(
      tracker.setTrack(song("b"), storyId: nil, finalPosition: 200, at: clock).map(\.event), [.skip])
  }

  func testRepeatWithin24h() {
    let tracker = ListeningTracker()
    var clock = t0
    _ = tracker.setTrack(song("a", 60), storyId: nil, finalPosition: nil, at: clock)
    play(tracker, from: 0, seconds: 60, clock: &clock)
    // Repeat-one: the same song is set again.
    let closed = tracker.setTrack(song("a", 60), storyId: nil, finalPosition: 60, at: clock)
    XCTAssertEqual(closed.map(\.event), [.complete])
    clock += 3600
    XCTAssertEqual(tracker.tick(position: 0, isPlaying: true, at: clock).map(\.event), [.repeat])
  }

  func testStartAfter24h() {
    let tracker = ListeningTracker(recentStarts: ["a": t0])
    var clock = t0 + 25 * 3600
    _ = tracker.setTrack(song("a"), storyId: nil, finalPosition: nil, at: clock)
    XCTAssertEqual(play(tracker, from: 0, seconds: 1, clock: &clock).map(\.event), [.start])
  }

  func testRepeatSeededFromLogAfterRestart() {
    // App restart: the new tracker learns earlier starts from the log.
    let earlier = [
      ListeningEvent(songId: "a", event: .start, position: 0, at: t0),
      ListeningEvent(songId: "a", event: .skip, position: 3, at: t0 + 3),
      ListeningEvent(songId: "b", event: .start, position: 0, at: t0 + 5),
    ]
    let tracker = ListeningTracker()
    tracker.seed(recentStarts: ListeningTracker.lastStarts(in: earlier))
    var clock = t0 + 7200
    // The restored queue resumes "a" at 95 s; nothing is written until it plays.
    _ = tracker.setTrack(song("a"), storyId: nil, finalPosition: nil, at: clock)
    XCTAssertEqual(tracker.tick(position: 95, isPlaying: false, at: clock), [])
    let opened = play(tracker, from: 95, seconds: 1, clock: &clock)
    XCTAssertEqual(opened.map(\.event), [.repeat])
    XCTAssertEqual(opened.first?.position, 95)
  }

  func testNeverPlayedWritesNothing() {
    let tracker = ListeningTracker()
    _ = tracker.setTrack(song("a"), storyId: nil, finalPosition: nil, at: t0)
    _ = tracker.tick(position: 0, isPlaying: false, at: t0)
    XCTAssertEqual(tracker.setTrack(song("b"), storyId: nil, finalPosition: 0, at: t0), [])
  }

  func testFinishAtEndOfQueueThenReplay() {
    let tracker = ListeningTracker()
    var clock = t0
    _ = tracker.setTrack(song("a", 30), storyId: "s", finalPosition: nil, at: clock)
    play(tracker, from: 0, seconds: 30, clock: &clock)
    XCTAssertEqual(tracker.finish(finalPosition: 30, at: clock).map(\.event), [.complete])
    XCTAssertEqual(tracker.finish(finalPosition: 30, at: clock), [])
    // Play pressed again on the finished song.
    XCTAssertEqual(play(tracker, from: 0, seconds: 1, clock: &clock).map(\.event), [.repeat])
  }
}

final class ListeningLogStoreTests: XCTestCase {
  func tempLog() throws -> ListeningLog {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("ListeningLogTests-\(UUID().uuidString)", isDirectory: true)
    return ListeningLog(fileURL: dir.appendingPathComponent("sub/listening.jsonl"))
  }

  func event(_ id: String, _ kind: ListeningEvent.Kind) -> ListeningEvent {
    ListeningEvent(
      songId: id, albumId: "al", artistId: "ar", storyId: "best-albums-2026", event: kind,
      position: 1.5, at: Date(timeIntervalSince1970: 1_800_000_000))
  }

  func testAppendAndReadBack() throws {
    let log = try tempLog()
    log.append(event("a", .start))
    log.append([event("a", .skip), event("b", .start)])
    log.flush()
    let read = log.readAll()
    XCTAssertEqual(read, [event("a", .start), event("a", .skip), event("b", .start)])
    let text = try String(contentsOf: log.fileURL, encoding: .utf8)
    XCTAssertEqual(text.split(separator: "\n").count, 3)
    XCTAssertTrue(text.contains("\"event\":\"start\""))
    XCTAssertTrue(text.contains("\"at\":\"2027-01-15T08:00:00Z\""))
  }

  func testCorruptLastLineIsSkippedAndNextAppendStartsFreshLine() throws {
    let log = try tempLog()
    log.append(event("a", .start))
    log.flush()
    // A crash mid-write leaves half a line and no newline.
    let handle = try FileHandle(forWritingTo: log.fileURL)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data("{\"songId\":\"b\",\"ev".utf8))
    try handle.close()
    XCTAssertEqual(log.readAll(), [event("a", .start)])

    log.append(event("c", .complete))
    log.flush()
    XCTAssertEqual(log.readAll(), [event("a", .start), event("c", .complete)])
  }

  func testMissingFileReadsEmpty() throws {
    XCTAssertEqual(try tempLog().readAll(), [])
  }

  func testAsyncRead() throws {
    let log = try tempLog()
    log.append(event("a", .repeat))
    let done = expectation(description: "read")
    log.readAll(callbackQueue: .main) { events in
      XCTAssertEqual(events.map(\.event), [.repeat])
      done.fulfill()
    }
    wait(for: [done], timeout: 2)
  }
}
