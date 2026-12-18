//
//  FloStoriesUITests.swift
//  floUITests
//
//  One test per Flo Stories user flow. State comes only from launch arguments
//  (DEBUG hooks in the app), never from what an earlier test or a manual session
//  left on the simulator:
//  - `-FLOUITest YES`: logged out, animations off (App.swift).
//  - `-FLOStoriesServerURL http://127.0.0.1:9`: a server that refuses at once, so
//    the stories feed shows the bundled story and the offline status, without the tower.
//  No `sleep`: every step waits for an element or a predicate.
//

import XCTest

final class FloStoriesUITests: XCTestCase {
  private let storyID = "best-albums-2026"
  /// Nothing listens on port 9 (discard): the sync fails fast and offline.
  private let deadStoriesServer = "http://127.0.0.1:9"

  override func setUpWithError() throws {
    continueAfterFailure = false
    // -FLOUITest deletes the saved login: never on the simulator kept logged in for
    // the live-server tests (Tools/live-tests.sh).
    try XCTSkipIf(
      ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] == "flo-live",
      "flo-live keeps a real login; offline UI tests run on another simulator.")
  }

  private func launch(_ extra: [String] = []) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = [
      "-FLOUITest", "YES",
      "-FLOStoriesServerURL", deadStoriesServer,
    ] + extra
    app.launch()
    return app
  }

  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any).matching(identifier: id).firstMatch
  }

  @discardableResult
  private func waitFor(
    _ element: XCUIElement, timeout: TimeInterval = 15, file: StaticString = #filePath,
    line: UInt = #line
  ) -> XCUIElement {
    XCTAssertTrue(
      element.waitForExistence(timeout: timeout), "missing: \(element)", file: file, line: line)
    return element
  }

  private func waitUntil(
    _ format: String, _ element: XCUIElement, timeout: TimeInterval = 15,
    file: StaticString = #filePath, line: UInt = #line
  ) {
    let expectation = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: format), object: element)
    XCTAssertEqual(
      XCTWaiter().wait(for: [expectation], timeout: timeout), .completed,
      "\(format) never held for \(element)", file: file, line: line)
  }

  /// Home → Stories: the bundled story is listed even though the server is unreachable.
  private func openStoriesList(_ app: XCUIApplication) -> XCUIElement {
    waitFor(element(app, "home-stories")).tap()
    return waitFor(element(app, "story-row-\(storyID)"))
  }

  // MARK: Stories list and sync status (S5a, S7)

  func testStoriesListShowsBundledStoryAndOfflineStatus() {
    let app = launch()
    let row = openStoriesList(app)
    XCTAssertTrue(row.label.contains("The Best Albums of 2026"), row.label)

    let status = element(app, "stories-sync-status")
    waitFor(status)
    waitUntil("label CONTAINS 'Offline'", status)
  }

  // MARK: Pull-to-refresh (fix/story-pull-refresh-albums)

  func testPullToRefreshRunsAnotherSyncAndKeepsTheStory() {
    let app = launch()
    let row = openStoriesList(app)
    let status = element(app, "stories-sync-status")
    waitUntil("label CONTAINS 'Offline'", status)

    // Drag the list down from the row: the refresh also reloads albums, which must
    // not throw the user out of the list or drop the bundled story.
    let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 400)))

    waitUntil("label CONTAINS 'Offline'", status)
    XCTAssertTrue(element(app, "story-row-\(storyID)").exists)
    XCTAssertTrue(app.navigationBars["Stories"].exists)
  }

  // MARK: Story reader (S2, S3, S5a)

  func testOpeningAStoryShowsAlbumCardsAndTheOfflineBar() {
    let app = launch()
    openStoriesList(app).tap()

    waitFor(element(app, "story-offline-bar"))
    // The first album card of the bundled story ("Before The World Blows" folds to this id).
    let firstAlbum = app.descendants(matching: .any)
      .matching(NSPredicate(format: "identifier BEGINSWITH 'story-album-'")).firstMatch
    waitFor(firstAlbum)
  }

  // MARK: What I loved (S8, v2 listening log)

  func testWhatILovedShowsTheSeededLogAndSwitchesPeriods() {
    let app = launch(["-FLOLovedSeed", "YES"])
    waitFor(element(app, "home-loved")).tap()

    let picker = waitFor(element(app, "loved-window"))
    XCTAssertFalse(element(app, "loved-empty").exists, "seeded log shows as empty")
    waitFor(app.staticTexts["Most repeated"])

    // Every period segment can be picked; the screen never crashes or empties the picker.
    let segments = picker.buttons
    XCTAssertGreaterThan(segments.count, 1)
    for i in 0..<segments.count {
      segments.element(boundBy: i).tap()
      waitUntil("isSelected == true", segments.element(boundBy: i))
    }
  }

  // MARK: Preferences: stories server (S7)

  func testPreferencesFlagsAnUnencryptedStoriesServer() {
    let app = launch(["-FLOOpenPreferences", "YES"])
    let field = waitFor(element(app, "stories-server-url"), timeout: 20)
    XCTAssertEqual(field.value as? String, deadStoriesServer)
    waitFor(element(app, "stories-server-unencrypted"))
  }

  // MARK: Login (fix/stay-logged-in)

  func testLoggedOutLoginFormIsPrefilledWithTheSavedServer() {
    let server = "http://navidrome.uitest.invalid:4533"
    let app = launch(["-serverURL", server, "-FLOOpenLogin", "YES"])

    let field = waitFor(element(app, "login-server-url"), timeout: 20)
    XCTAssertEqual(field.value as? String, server)
    // No saved password after -FLOUITest, so the user is not silently logged in.
    XCTAssertTrue(element(app, "login-password").exists)
  }

  // MARK: Offline (S2, -FLOForceOffline)

  func testForcedOfflineStillListsAndOpensTheStory() {
    let app = launch(["-FLOForceOffline", "YES"])
    openStoriesList(app).tap()
    waitFor(element(app, "story-offline-bar"))
  }
}
