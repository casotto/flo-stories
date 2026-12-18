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
}
