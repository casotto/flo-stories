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

final class ListeningLogStoreTests: XCTestCase {
  static func makeLog() -> ListeningLog {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("ListeningLogTests-\(UUID().uuidString)", isDirectory: true)
    return ListeningLog(fileURL: dir.appendingPathComponent("sub/listening.jsonl"))
  }

  func tempLog() throws -> ListeningLog { Self.makeLog() }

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
