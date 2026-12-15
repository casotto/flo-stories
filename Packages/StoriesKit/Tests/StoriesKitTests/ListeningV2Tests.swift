import XCTest

@testable import StoriesKit

/// Drives the v2 tracker and the v1 reference tracker with the same player callbacks.
/// The v2 records go through a real log file (encode + decode), and the events derived
/// from them must equal what the v1 tracker wrote.
final class TrackerPair {
  let old: V1ListeningTracker
  let new: ListeningTracker
  let log: ListeningLog
  var oldEvents: [ListeningEvent] = []
  var records: [ListeningRecord] = []

  init(log: ListeningLog? = nil, recentStarts: [String: Date] = [:]) {
    old = V1ListeningTracker(recentStarts: recentStarts)
    new = ListeningTracker(environment: {
      PlayEnvironment(offline: false, route: "headphones", device: "iPhone17,1", app: "0.3.0")
    })
    self.log = log ?? ListeningLogStoreTests.makeLog()
  }

  func emit(_ r: [ListeningRecord]) {
    records += r
    log.append(r)
  }

  func setTrack(
    _ t: ListeningTrack?, story: String? = nil, block: String? = nil, final: Double?, at: Date,
    end: PlayEnd? = nil
  ) {
    oldEvents += old.setTrack(t, storyId: story, finalPosition: final, at: at)
    emit(
      new.setTrack(
        t, context: PlayContext(storyId: story, storyBlock: block, source: story == nil ? "album" : "story"),
        finalPosition: final, at: at, end: end))
  }

  func tick(_ position: Double, playing: Bool = true, at: Date) {
    oldEvents += old.tick(position: position, isPlaying: playing, at: at)
    emit(new.tick(position: position, isPlaying: playing, at: at))
  }

  /// One-second ticks from `from` for `seconds` (inclusive), advancing `clock`.
  func play(from: Double, seconds: Int, playing: Bool = true, clock: inout Date) {
    for i in 0...seconds {
      tick(from + (playing ? Double(i) : 0), playing: playing, at: clock)
      clock += 1
    }
  }

  func seek(to: Double, at: Date) {
    old.seek(to: to)
    emit(new.seek(to: to, at: at))
  }

  func finish(final: Double?, at: Date, end: PlayEnd? = nil) {
    oldEvents += old.finish(finalPosition: final, at: at)
    emit(new.finish(finalPosition: final, at: at, end: end))
  }

  /// Events derived from the file, after a decode round trip.
  func derived() -> [ListeningEvent] {
    log.flush()
    return log.readAll()
  }

  var plays: [PlayRecord] { records.compactMap { if case .play(let p) = $0 { return p } else { return nil } } }
  var segs: [SegmentRecord] { records.compactMap { if case .seg(let s) = $0 { return s } else { return nil } } }
  var seeks: [SeekRecord] { records.compactMap { if case .seek(let s) = $0 { return s } else { return nil } } }
}

final class ListeningV2TrackerTests: XCTestCase {
  let t0 = Date(timeIntervalSince1970: 1_800_000_000)
  func song(_ id: String, _ duration: Double = 200) -> ListeningTrack {
    ListeningTrack(
      songId: id, albumId: "al", artistId: "ar", duration: duration, title: id, artist: "BoC",
      album: "Inferno")
  }

  func assertSameAsV1(_ pair: TrackerPair, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(pair.derived(), pair.oldEvents, file: file, line: line)
  }

  // MARK: Scenarios from the brief

  func testPlainCompletePlay() {
    let pair = TrackerPair()
    var clock = t0
    pair.setTrack(song("a", 100), story: "best-albums-2026", block: "inferno", final: nil, at: clock)
    pair.play(from: 0, seconds: 99, clock: &clock)
    // Gapless advance: the outgoing item's own time is the end.
    pair.setTrack(song("b"), final: 100, at: clock, end: .end)

    XCTAssertEqual(pair.segs.count, 1)
    XCTAssertEqual(pair.segs[0].from, 0)
    XCTAssertEqual(pair.segs[0].to, 100)
    XCTAssertEqual(pair.segs[0].why, .end)
    XCTAssertEqual(pair.plays.count, 1)
    let p = pair.plays[0]
    XCTAssertEqual(p.end, .end)
    XCTAssertEqual(p.songId, "a")
    XCTAssertEqual(p.storyId, "best-albums-2026")
    XCTAssertEqual(p.storyBlock, "inferno")
    XCTAssertEqual(p.source, "story")
    XCTAssertEqual(p.route, "headphones")
    XCTAssertEqual(p.offline, false)
    XCTAssertEqual(p.startedAt, t0)
    XCTAssertEqual(p.endedAt, clock)
    XCTAssertEqual(pair.segs[0].play, p.id)
    // Records follow the play: seg first, then the play.
    XCTAssertEqual(pair.records.map(\.id), [pair.segs[0].id, p.id])
    XCTAssertEqual(pair.derived().map(\.event), [.start, .complete])
    assertSameAsV1(pair)
  }

  func testSkip() {
    let pair = TrackerPair()
    var clock = t0
    pair.setTrack(song("a"), story: "s1", final: nil, at: clock)
    pair.play(from: 0, seconds: 10, clock: &clock)
    pair.setTrack(song("b"), story: "s1", final: 10, at: clock, end: .next)
    XCTAssertEqual(pair.plays.map(\.end), [.next])
    XCTAssertEqual(pair.segs.map(\.why), [.leave])
    XCTAssertEqual(pair.derived().map(\.event), [.start, .skip])
    XCTAssertEqual(pair.derived().last?.played, 10)
    assertSameAsV1(pair)
  }

  func testSeekBackMidSong() {
    let pair = TrackerPair()
    var clock = t0
    pair.setTrack(song("a", 300), final: nil, at: clock)
    pair.play(from: 0, seconds: 118, clock: &clock)  // ticks 0...118
    pair.seek(to: 64, at: clock)
    pair.play(from: 64, seconds: 236, clock: &clock)  // 64...300
    pair.setTrack(song("b"), final: 300, at: clock, end: .end)

    XCTAssertEqual(pair.seeks.count, 1)
    let k = pair.seeks[0]
    XCTAssertEqual(k.from, 118)
    XCTAssertEqual(k.to, 64)
    XCTAssertLessThan(k.to, k.from)
    XCTAssertEqual(pair.segs.map { [$0.from, $0.to] }, [[0, 118], [64, 300]])
    XCTAssertEqual(pair.segs.map(\.why), [.seek, .end])
    let p = pair.plays[0]
    XCTAssertEqual(Set(pair.segs.map(\.play) + [k.play]), [p.id])
    XCTAssertEqual(pair.derived().map(\.event), [.start, .complete])
    XCTAssertEqual(pair.derived().last?.played, 354)
    assertSameAsV1(pair)
  }

  func testDetectedJumpIsASeek() {
    let pair = TrackerPair()
    var clock = t0
    pair.setTrack(song("a", 200), final: nil, at: clock)
    pair.play(from: 0, seconds: 5, clock: &clock)
    pair.seek(to: 150, at: clock)
    pair.play(from: 150, seconds: 5, clock: &clock)
    pair.tick(190, at: clock)  // the player jumped on its own
    clock += 1
    pair.play(from: 190, seconds: 10, clock: &clock)
    pair.setTrack(song("b"), final: 200, at: clock)
    XCTAssertEqual(pair.seeks.map { [$0.from, $0.to] }, [[5, 150], [155, 190]])
    XCTAssertEqual(pair.segs.map { [$0.from, $0.to] }, [[0, 5], [150, 155], [190, 200]])
    XCTAssertEqual(pair.new.playedSeconds, 0)
    // Reaches the end, but only 20 s heard: skip.
    XCTAssertEqual(pair.derived().map(\.event), [.start, .skip])
    XCTAssertEqual(pair.derived().last?.played, 20)
    XCTAssertEqual(pair.plays.first?.end, .end)
    assertSameAsV1(pair)
  }

  func testPauseAndResume() {
    let pair = TrackerPair()
    var clock = t0
    pair.setTrack(song("a", 200), final: nil, at: clock)
    pair.play(from: 0, seconds: 20, clock: &clock)
    // Paused at 20 s for an hour of wall clock.
    pair.play(from: 20, seconds: 3600, playing: false, clock: &clock)
    XCTAssertEqual(pair.new.playedSeconds, 20)
    pair.play(from: 20, seconds: 5, clock: &clock)
    XCTAssertEqual(pair.new.playedSeconds, 25)
    pair.setTrack(song("b"), final: 25, at: clock, end: .next)
    XCTAssertEqual(pair.segs.map { [$0.from, $0.to] }, [[0, 20], [20, 25]])
    XCTAssertEqual(pair.segs.map(\.why), [.pause, .leave])
    XCTAssertEqual(pair.segs[0].at, t0 + 21)  // first paused tick
    XCTAssertTrue(pair.seeks.isEmpty)
    XCTAssertEqual(pair.derived().map(\.event), [.start, .skip])
    assertSameAsV1(pair)
  }

  func testExplicitPauseClosesSegmentWithoutTicks() {
    let tracker = ListeningTracker()
    var clock = t0
    _ = tracker.setTrack(song("a"), storyId: nil, finalPosition: nil, at: clock)
    for i in 0...10 {
      _ = tracker.tick(position: Double(i), isPlaying: true, at: clock)
      clock += 1
    }
    let out = tracker.pause(position: 10.4, at: clock)
    guard case .seg(let s)? = out.first else { return XCTFail("no seg") }
    XCTAssertEqual([s.from, s.to], [0, 10.4])
    XCTAssertEqual(s.why, .pause)
    // A later paused tick does not close it twice.
    XCTAssertEqual(tracker.tick(position: 10.4, isPlaying: false, at: clock + 1), [])
  }

  func testCrossfadeAdvance() {
    // With crossfade the outgoing song is promoted away at its end while the
    // incoming one has been audible for a few seconds.
    let pair = TrackerPair()
    var clock = t0
    pair.setTrack(song("a", 100), final: nil, at: clock)
    pair.play(from: 0, seconds: 98, clock: &clock)
    pair.setTrack(song("b"), final: 99.8, at: clock, end: .end)
    pair.play(from: 0, seconds: 3, clock: &clock)
    XCTAssertEqual(pair.segs.last?.to, 99.8)
    XCTAssertEqual(pair.segs.last?.why, .end)
    // "b" is open: its play record is written when it ends.
    XCTAssertEqual(pair.derived().map(\.event), [.start, .complete])
    XCTAssertEqual(pair.new.snapshot?.track.songId, "b")
    pair.finish(final: 3, at: clock, end: .stop)
    XCTAssertEqual(pair.derived().map(\.event), [.start, .complete, .start, .skip])
    assertSameAsV1(pair)
  }

  func testNoEndReasonInfersEndOrPick() {
    let tracker = ListeningTracker()
    _ = tracker.setTrack(song("a", 100), storyId: nil, finalPosition: nil, at: t0)
    _ = tracker.tick(position: 0, isPlaying: true, at: t0)
    _ = tracker.tick(position: 1, isPlaying: true, at: t0 + 1)
    let left = tracker.finish(finalPosition: 1, at: t0 + 1)
    guard case .play(let p1)? = left.last else { return XCTFail() }
    XCTAssertEqual(p1.end, .pick)
    _ = tracker.tick(position: 98, isPlaying: true, at: t0 + 2)
    let ended = tracker.finish(finalPosition: 99, at: t0 + 3)
    guard case .play(let p2)? = ended.last else { return XCTFail() }
    XCTAssertEqual(p2.end, .end)
  }

  func testStaleTickAfterSeekIsIgnored() {
    let tracker = ListeningTracker()
    var clock = t0
    _ = tracker.setTrack(song("a"), storyId: nil, finalPosition: nil, at: clock)
    for i in 0...30 {
      _ = tracker.tick(position: Double(i), isPlaying: true, at: clock)
      clock += 1
    }
    let seek = tracker.seek(from: 30.5, to: 10, at: clock)
    XCTAssertEqual(seek.count, 2)  // seg + seek
    // The player has not moved yet: a tick still reports 31.
    XCTAssertEqual(tracker.tick(position: 31, isPlaying: true, at: clock + 0.2), [])
    XCTAssertEqual(tracker.tick(position: 11, isPlaying: true, at: clock + 1), [])
    XCTAssertEqual(tracker.position, 11)
  }

  // MARK: Old tracker scenarios, now through v2

  func testRepeatOneWithin24h() {
    let pair = TrackerPair()
    var clock = t0
    pair.setTrack(song("a", 60), final: nil, at: clock)
    pair.play(from: 0, seconds: 60, clock: &clock)
    pair.setTrack(song("a", 60), final: 60, at: clock)
    clock += 3600
    pair.tick(0, at: clock)
    pair.finish(final: 0, at: clock + 1)
    XCTAssertEqual(pair.derived().map(\.event), [.start, .complete, .repeat, .skip])
    assertSameAsV1(pair)
  }

  func testNeverPlayedWritesNothing() {
    let pair = TrackerPair()
    pair.setTrack(song("a"), final: nil, at: t0)
    pair.tick(0, playing: false, at: t0)
    pair.setTrack(song("b"), final: 0, at: t0)
    XCTAssertEqual(pair.records, [])
    XCTAssertNil(pair.new.snapshot)
    assertSameAsV1(pair)
  }

  func testFinishAtEndOfQueueThenReplay() {
    let pair = TrackerPair()
    var clock = t0
    pair.setTrack(song("a", 30), story: "s", final: nil, at: clock)
    pair.play(from: 0, seconds: 30, clock: &clock)
    pair.finish(final: 30, at: clock, end: .end)
    pair.finish(final: 30, at: clock)
    XCTAssertEqual(pair.plays.count, 1)
    pair.play(from: 0, seconds: 1, clock: &clock)
    pair.finish(final: 1, at: clock, end: .stop)
    XCTAssertEqual(pair.plays.map(\.end), [.end, .stop])
    XCTAssertEqual(pair.derived().map(\.event), [.start, .complete, .repeat, .skip])
    assertSameAsV1(pair)
  }

  func testLeftLateHasNoClosingEvent() {
    let pair = TrackerPair()
    var clock = t0
    pair.setTrack(song("a", 240), final: nil, at: clock)
    pair.play(from: 0, seconds: 180, clock: &clock)
    pair.setTrack(song("b"), final: 180, at: clock, end: .next)
    XCTAssertEqual(pair.plays.count, 1)
    XCTAssertEqual(pair.derived().map(\.event), [.start])
    assertSameAsV1(pair)
  }

  // MARK: Kill and relaunch

  func testKillAndRelaunchRecovery() throws {
    let log = ListeningLogStoreTests.makeLog()
    let tracker = ListeningTracker()
    let recorder = ListeningRecorder(log: log, tracker: tracker)
    var clock = t0
    recorder.commit(
      tracker.setTrack(song("a", 300), context: PlayContext(storyId: "s"), finalPosition: nil, at: clock),
      at: clock)
    for i in 0...42 {
      recorder.commit(tracker.tick(position: Double(i), isPlaying: true, at: clock), at: clock)
      clock += 1
    }
    log.flush()
    // Nothing in the log yet; the open play is on disk, at most 5 s old.
    XCTAssertEqual(log.readRecords(), [])
    let saved = try XCTUnwrap(log.readOpenPlay())
    XCTAssertGreaterThanOrEqual(saved.lastPos, 37)
    XCTAssertEqual(saved.segFrom, 0)
    // While it plays, "What I loved" already sees the opening.
    XCTAssertEqual(log.readAll().map(\.event), [.start])

    // The app is killed here. Next launch:
    let relaunched = ListeningLog(fileURL: log.fileURL)
    relaunched.recoverOpenPlay()
    let tracker2 = ListeningTracker()
    let recorder2 = ListeningRecorder(log: relaunched, tracker: tracker2)
    // The restored queue sets the same song without playing: saves nothing open.
    recorder2.commit(tracker2.setTrack(song("a", 300), storyId: "s", finalPosition: nil, at: clock), at: clock)
    relaunched.flush()

    let records = relaunched.readRecords()
    XCTAssertEqual(records.count, 2)
    guard case .seg(let seg) = records[0], case .play(let play) = records[1] else {
      return XCTFail("\(records)")
    }
    XCTAssertEqual(play.end, .kill)
    XCTAssertEqual(play.endedAt, saved.lastAt)
    XCTAssertEqual(play.endPos, saved.lastPos)
    XCTAssertEqual(seg.from, 0)
    XCTAssertEqual(seg.to, saved.lastPos)
    XCTAssertEqual(seg.play, play.id)
    XCTAssertEqual(seg.why, .leave)
    XCTAssertNil(relaunched.readOpenPlay())
    // A kill says nothing about the song: opening only.
    XCTAssertEqual(relaunched.readAll().map(\.event), [.start])
    // Recovering again writes nothing more.
    relaunched.recoverOpenPlay()
    relaunched.flush()
    XCTAssertEqual(relaunched.readRecords().count, 2)
  }

  func testCleanCloseRemovesOpenPlay() {
    let log = ListeningLogStoreTests.makeLog()
    let tracker = ListeningTracker()
    let recorder = ListeningRecorder(log: log, tracker: tracker)
    recorder.commit(tracker.setTrack(song("a"), storyId: nil, finalPosition: nil, at: t0), at: t0)
    recorder.commit(tracker.tick(position: 0, isPlaying: true, at: t0), at: t0)
    log.flush()
    XCTAssertNotNil(log.readOpenPlay())
    recorder.commit(tracker.finish(finalPosition: 1, at: t0 + 1, end: .stop), at: t0 + 1)
    log.flush()
    XCTAssertNil(log.readOpenPlay())
  }

  // MARK: Mixed v1 + v2 file

  func testMixedV1AndV2FileDerivesWhatV1Wrote() throws {
    let log = ListeningLogStoreTests.makeLog()
    // Session 1, before the update: the v1 tracker wrote events.
    let v1 = V1ListeningTracker()
    var clock = t0
    var session1: [ListeningEvent] = []
    session1 += v1.setTrack(song("a", 100), storyId: "s", finalPosition: nil, at: clock)
    for i in 0...99 {
      session1 += v1.tick(position: Double(i), isPlaying: true, at: clock)
      clock += 1
    }
    session1 += v1.setTrack(song("b", 200), storyId: "s", finalPosition: 100, at: clock)
    for i in 0...12 {
      session1 += v1.tick(position: Double(i), isPlaying: true, at: clock)
      clock += 1
    }
    session1 += v1.finish(finalPosition: 12, at: clock)
    log.append(session1)
    log.flush()
    XCTAssertEqual(session1.map(\.event), [.start, .complete, .start, .skip])

    // Session 2, an hour later, after the update: v2 records into the same file.
    clock += 3600
    let pair = TrackerPair(log: log, recentStarts: V1ListeningTracker.lastStarts(in: session1))
    pair.setTrack(song("a", 100), story: "s", final: nil, at: clock)
    pair.play(from: 0, seconds: 40, clock: &clock)
    pair.seek(to: 20, at: clock)
    pair.play(from: 20, seconds: 80, clock: &clock)
    pair.setTrack(song("c", 300), final: 100, at: clock, end: .end)
    pair.play(from: 0, seconds: 8, clock: &clock)
    pair.setTrack(song("b", 200), final: 8, at: clock, end: .next)
    pair.play(from: 0, seconds: 150, clock: &clock)
    pair.finish(final: 150, at: clock, end: .stop)

    // A line cut short by a crash, and a line from the future, are skipped.
    let handle = try FileHandle(forWritingTo: log.fileURL)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data("{\"t\":\"zzz\",\"v\":3}\n{\"t\":\"play\",\"id\":\"X".utf8))
    try handle.close()

    let text = try String(contentsOf: log.fileURL, encoding: .utf8)
    XCTAssertEqual(text.split(separator: "\n").filter { $0.contains("\"event\":") }.count, 4)
    let derived = log.readAll()
    XCTAssertEqual(derived, session1 + pair.oldEvents)
    XCTAssertEqual(
      derived.map(\.event),
      [.start, .complete, .start, .skip, .repeat, .complete, .start, .skip, .repeat])
    // And "What I loved" is unchanged.
    XCTAssertEqual(
      ListeningSummary.build(records: log.readRecords(), now: clock),
      ListeningSummary.build(session1 + pair.oldEvents, now: clock))
  }

  // MARK: Format

  func testRecordLineFormat() throws {
    let at = Date(timeIntervalSince1970: 1_797_235_923.125)  // 2026-12-14T08:12:03.125Z
    let play = PlayRecord(
      id: UUID().uuidString, songId: "s1", title: "Inferno", duration: 312.4, startedAt: at,
      endedAt: at, end: .next, startPos: 0, endPos: 61, storyId: "best-albums-2026",
      storyBlock: "inferno", source: "story", offline: true, route: "headphones", device: "iPhone",
      app: "0.3.0")
    let line = try XCTUnwrap(ListeningLog.line(.play(play)))
    XCTAssertTrue(line.contains("\"t\":\"play\""), line)
    XCTAssertTrue(line.contains("\"v\":2"), line)
    XCTAssertTrue(line.contains("\"startedAt\":\"2026-12-14T08:12:03.125Z\""), line)
    XCTAssertTrue(line.contains("\"end\":\"next\""), line)
    XCTAssertEqual(play.id, play.id.uppercased())
    let back = try ListeningLog.decoder.decode(ListeningRecord.self, from: Data(line.utf8))
    guard case .play(let p) = back else { return XCTFail() }
    XCTAssertEqual(p.startedAt.timeIntervalSince1970, at.timeIntervalSince1970, accuracy: 0.001)
    XCTAssertEqual(p.end, .next)

    let seg = ListeningLog.line(
      .seg(SegmentRecord(id: "S", play: "P", from: 61, to: 118.5, at: at, why: .seek)))!
    XCTAssertEqual(
      seg,
      "{\"at\":\"2026-12-14T08:12:03.125Z\",\"from\":61,\"id\":\"S\",\"play\":\"P\",\"t\":\"seg\",\"to\":118.5,\"v\":2,\"why\":\"seek\"}"
    )
    let seek = ListeningLog.line(.seek(SeekRecord(id: "K", play: "P", from: 118.5, to: 64, at: at)))!
    XCTAssertEqual(
      seek,
      "{\"at\":\"2026-12-14T08:12:03.125Z\",\"from\":118.5,\"id\":\"K\",\"play\":\"P\",\"t\":\"seek\",\"to\":64,\"v\":2}"
    )
    let read = ListeningLog.line(
      .read(ReadRecord(id: "R", storyId: "best-albums-2026", block: "inferno", at: at, saved: true)))!
    XCTAssertEqual(
      read,
      "{\"at\":\"2026-12-14T08:12:03.125Z\",\"block\":\"inferno\",\"id\":\"R\",\"saved\":true,\"storyId\":\"best-albums-2026\",\"t\":\"read\",\"v\":2}"
    )
  }

  func testDuplicateIdsCountOnce() {
    let at = t0
    let play = PlayRecord(
      id: "P", songId: "a", duration: 100, startedAt: at, endedAt: at + 100, end: .end,
      startPos: 0, endPos: 100)
    let seg = SegmentRecord(id: "S", play: "P", from: 0, to: 100, at: at + 100, why: .end)
    let records: [ListeningRecord] = [.seg(seg), .play(play), .seg(seg), .play(play)]
    XCTAssertEqual(ListeningDerivation.events(from: records).map(\.event), [.start, .complete])
    XCTAssertEqual(ListeningDerivation.events(from: records).last?.played, 100)
  }
}

final class ReadLogThrottleTests: XCTestCase {
  let t0 = Date(timeIntervalSince1970: 1_800_000_000)

  func testThrottlePerStory() {
    let throttle = ReadLogThrottle()
    // The first position of a story is written at once.
    XCTAssertEqual(throttle.note(storyId: "s", block: "b1", saved: false, at: t0)?.block, "b1")
    // Scrolling on: held back for 30 s.
    XCTAssertNil(throttle.note(storyId: "s", block: "b2", saved: false, at: t0 + 5))
    XCTAssertNil(throttle.note(storyId: "s", block: "b3", saved: false, at: t0 + 29))
    // Another story is throttled on its own.
    XCTAssertEqual(throttle.note(storyId: "t", block: "x", saved: true, at: t0 + 10)?.saved, true)
    // After 30 s the latest position goes through.
    let r = throttle.note(storyId: "s", block: "b4", saved: false, at: t0 + 31)
    XCTAssertEqual(r?.block, "b4")
    XCTAssertEqual(r?.storyId, "s")
    XCTAssertEqual(r?.at, t0 + 31)
    // The same snapshot again is never rewritten.
    XCTAssertNil(throttle.note(storyId: "s", block: "b4", saved: false, at: t0 + 100))
    // Saving the story for offline is a change.
    XCTAssertEqual(throttle.note(storyId: "s", block: "b4", saved: true, at: t0 + 140)?.saved, true)
  }

  func testLeaveWritesHeldBackPosition() {
    let throttle = ReadLogThrottle()
    _ = throttle.note(storyId: "s", block: "b1", saved: false, at: t0)
    XCTAssertNil(throttle.note(storyId: "s", block: "b2", saved: false, at: t0 + 3))
    let left = throttle.leave(storyId: "s", at: t0 + 4)
    XCTAssertEqual(left?.block, "b2")
    XCTAssertEqual(left?.at, t0 + 4)
    // Nothing new: leaving again writes nothing.
    XCTAssertNil(throttle.leave(storyId: "s", at: t0 + 5))
    XCTAssertNil(throttle.leave(storyId: "unknown", at: t0 + 5))
  }

  func testRecordsAreV2WithUpperCaseUUID() {
    let r = ReadLogThrottle().note(storyId: "s", block: "b", saved: false, at: t0)!
    XCTAssertEqual(r.v, 2)
    XCTAssertEqual(r.t, "read")
    XCTAssertNotNil(UUID(uuidString: r.id))
    XCTAssertEqual(r.id, r.id.uppercased())
  }
}
