//
//  FloLiveServerUITests.swift
//  floUITests
//
//  Tests against the real tower: Navidrome (LAN http://192.168.1.10:4533) and the
//  stories server (Debug default http://192.168.1.10:3567). They run only through
//  `Tools/live-tests.sh`, on the `flo-live` simulator, where the user logged in once
//  by hand. Everywhere else they skip (no FLO_LIVE in the environment).
//
//  Never launch with `-FLOUITest` here: it deletes the saved login. Never run floTests
//  on `flo-live`: they run inside the app and overwrite its server URL.
//

import XCTest

final class FloLiveServerUITests: XCTestCase {
  private let storyID = "best-albums-2026"

  override func setUpWithError() throws {
    continueAfterFailure = false
    try XCTSkipUnless(
      ProcessInfo.processInfo.environment["FLO_LIVE"] == "1",
      "Live-server tests run only through Tools/live-tests.sh on the flo-live simulator.")
  }

  private func launch(_ extra: [String] = []) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = extra
    app.launch()
    return app
  }

  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any).matching(identifier: id).firstMatch
  }

  @discardableResult
  private func waitFor(
    _ element: XCUIElement, timeout: TimeInterval = 30, file: StaticString = #filePath,
    line: UInt = #line
  ) -> XCUIElement {
    XCTAssertTrue(
      element.waitForExistence(timeout: timeout), "missing: \(element)", file: file, line: line)
    return element
  }

  private func waitUntil(
    _ format: String, _ element: XCUIElement, timeout: TimeInterval = 30,
    file: StaticString = #filePath, line: UInt = #line
  ) {
    let expectation = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: format), object: element)
    XCTAssertEqual(
      XCTWaiter().wait(for: [expectation], timeout: timeout), .completed,
      "\(format) never held for \(element) (value: \(String(describing: element.value)))",
      file: file, line: line)
  }

  /// The Home status dot: online = logged in and the server answered.
  private func assertOnline(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    let dot = waitFor(element(app, "home-connection"), file: file, line: line)
    if dot.value as? String == "fresh-install" || dot.value as? String == "expired" {
      XCTFail(
        "Not logged in on flo-live (\(dot.value ?? "")). Log in once by hand: Tools/live-tests.sh --login",
        file: file, line: line)
    }
    waitUntil("value == 'online'", dot, file: file, line: line)
  }

  // MARK: Session

  func testSavedLoginIsRestoredAndTheServerAnswers() {
    let app = launch()
    assertOnline(app)
    XCTAssertFalse(element(app, "login-server-url").exists, "login sheet shown while logged in")
  }

  /// Navidrome's 24 h session timeout, forced: the app must log in again with the
  /// saved password, without showing the login form.
  func testExpiredSessionLogsInAgainSilently() {
    let app = launch(["-FLOExpireSession", "YES"])
    assertOnline(app)
    XCTAssertFalse(element(app, "login-server-url").exists, "login sheet shown after silent re-login")

    // And it stays logged in on the next plain launch.
    app.terminate()
    assertOnline(launch())
  }

  // MARK: Stories from the tower

  func testStoriesSyncFromTheTower() {
    let app = launch()
    assertOnline(app)
    waitFor(element(app, "home-stories")).tap()
    waitFor(element(app, "story-row-\(storyID)"))
    let status = waitFor(element(app, "stories-sync-status"))
    waitUntil("label CONTAINS 'Up to date' OR label CONTAINS 'Updated'", status)
  }

  /// Every album the bundled story embeds is in Navidrome, so every card must resolve
  /// to a playable album once the library has loaded.
  func testEveryStoryAlbumResolvesInTheLibrary() {
    let app = launch()
    assertOnline(app)
    waitFor(element(app, "home-stories")).tap()
    waitFor(element(app, "story-row-\(storyID)")).tap()

    // The library loads after the reader opens: wait for the first card to turn playable.
    waitFor(element(app, "story-play"), timeout: 60)

    let last = element(app, "story-album-orange")
    var swipes = 0
    repeat {
      XCTAssertFalse(
        element(app, "story-missing").exists,
        "an album card says “Not in your library yet” (after \(swipes) swipes)")
      XCTAssertFalse(element(app, "story-not-saved").exists, "a card thinks the app is offline")
      app.swipeUp()
      swipes += 1
    } while !(last.exists && last.isHittable) && swipes < 60
    XCTAssertTrue(last.exists, "never reached the story's last album")
    XCTAssertFalse(element(app, "story-missing").exists)
  }

  private func shot(_ app: XCUIApplication, _ name: String) {
    let a = XCTAttachment(screenshot: app.screenshot())
    a.name = name
    a.lifetime = .keepAlways
    add(a)
  }

  // MARK: Reading while playing (the user's subway flow)

  /// Open "442 Records Later", play an album, scroll on, open another album, then the
  /// "Back to story" pill. Each step must feel immediate: the reader used to refold the
  /// whole library on every redraw (66% CPU idle, 109% while playing).
  func testPlayScrollOpenAlbumAndBackToStoryStayFast() {
    let app = launch()
    assertOnline(app)
    waitFor(element(app, "home-stories")).tap()
    waitFor(element(app, "story-row-pack-rat-punk-2026")).tap()

    let play = waitFor(element(app, "story-play"), timeout: 60)
    play.tap()

    var t = Date()
    for _ in 0..<4 { app.swipeUp() }
    let scrolling = Date().timeIntervalSince(t)

    let openAlbums = app.descendants(matching: .any).matching(identifier: "story-open-album")
    let openAlbum = openAlbums.allElementsBoundByIndex.first { $0.isHittable }
    XCTAssertNotNil(openAlbum, "no visible “Open album” after scrolling")
    t = Date()
    openAlbum?.tap()
    let pill = waitFor(element(app, "back-to-story"), timeout: 10)
    let opening = Date().timeIntervalSince(t)

    shot(app, "1 album opened, pill showing")
    t = Date()
    pill.tap()
    // The album page closes and the pill goes away once the reader is on screen.
    XCTAssertTrue(pill.waitForNonExistence(timeout: 5), "pill still shown after tapping it")
    let back = Date().timeIntervalSince(t)
    shot(app, "2 right after tapping Back to story")
    // Back in the reader, at the place left (not the top): an "Open album" is on screen.
    // The album page shows no story elements: an "Open album" means the reader is back.
    waitFor(openAlbums.firstMatch, timeout: 5)
    shot(app, "3 back in the story")
    XCTAssertFalse(element(app, "back-to-story").exists, "pill still shown in the reader")

    let report = String(format: "4 swipes %.1f s, open album %.1f s, back to story %.1f s", scrolling, opening, back)
    XCTContext.runActivity(named: report) { _ in }
    print("FLO-TIMING \(report)")
    // Swipe time is mostly XCUITest waiting for the app to idle: reported, not asserted.
    // CPU while reading is guarded by StoryAlbumIndexTests and measured by hand (HANDOFF).
    // Generous: these include XCUITest waiting for idle; screenshots show ~1 s on device.
    XCTAssertLessThan(opening, 6, report)
    XCTAssertLessThan(back, 6, report)
  }
}
