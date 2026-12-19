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
    let screenshot = app.screenshot()
    let a = XCTAttachment(screenshot: screenshot)
    a.name = name
    a.lifetime = .keepAlways
    add(a)
    // FLO_SHOTS=<dir> (TEST_RUNNER_FLO_SHOTS): also write the PNG there, for docs/screens.
    if let dir = ProcessInfo.processInfo.environment["FLO_SHOTS"], !dir.isEmpty {
      let file = URL(fileURLWithPath: dir).appendingPathComponent(name.replacingOccurrences(of: " ", with: "-") + ".png")
      try? screenshot.pngRepresentation.write(to: file)
    }
  }

  /// labelgraph is tailnet-only; the Mac reaches it through an SSH tunnel
  /// (LABELGRAPH_URL=http://127.0.0.1:5225, see Tools/live-tests.sh).
  private var labelgraphArgs: [String] {
    let url = ProcessInfo.processInfo.environment["LABELGRAPH_URL"] ?? ""
    return url.isEmpty ? [] : ["-labelgraphURL", url]
  }

  private func openLibrary(_ app: XCUIApplication) {
    assertOnline(app)
    app.tabBars.buttons["Library"].firstMatch.tap()
  }

  // MARK: Library

  /// Albums open sorted by last played; the menu switches to recently added and back.
  func testLibraryAlbumsSortByLastPlayedOrRecentlyAdded() {
    let app = launch(["-playbackVolume", "0"])
    openLibrary(app)
    let menu = waitFor(element(app, "library.albumOrder"))
    let before = menu.label
    shot(app, "library-sort-1-default")

    menu.tap()
    waitFor(app.buttons["Recently added"]).tap()
    waitUntil("label CONTAINS 'Recently added'", menu)
    shot(app, "library-sort-2-recently-added")

    menu.tap()
    waitFor(app.buttons["Last played"]).tap()
    waitUntil("label CONTAINS 'Last played'", menu)
    shot(app, "library-sort-3-last-played")
    XCTContext.runActivity(named: "order before the test: \(before)") { _ in }
  }

  /// Library → Labels → a label page, from the real labelgraph.
  func testLabelsListOpensALabelPage() throws {
    try XCTSkipIf(labelgraphArgs.isEmpty, "Set LABELGRAPH_URL (SSH tunnel to labelgraph).")
    let app = launch(["-playbackVolume", "0"] + labelgraphArgs)
    openLibrary(app)
    let labels = waitFor(element(app, "library.labels"))
    if !labels.isHittable { app.swipeUp() }
    labels.tap()
    let row = waitFor(element(app, "labels.row"), timeout: 20)
    shot(app, "labels-1-list")
    row.tap()
    waitFor(element(app, "labelSubtitle"), timeout: 20)
    shot(app, "labels-2-label-page")
  }

  /// Grid variant of the Labels list, for the design review only (DEBUG flag).
  func testLabelsListGridVariantScreenshot() throws {
    try XCTSkipIf(labelgraphArgs.isEmpty, "Set LABELGRAPH_URL (SSH tunnel to labelgraph).")
    let app = launch(["-playbackVolume", "0", "-FLOLabelsLayout", "grid"] + labelgraphArgs)
    openLibrary(app)
    let labels = waitFor(element(app, "library.labels"))
    if !labels.isHittable { app.swipeUp() }
    labels.tap()
    waitFor(element(app, "labels.row"), timeout: 20)
    // Covers load per tile; give the first screen time to fill.
    _ = app.staticTexts["no-such-element"].waitForExistence(timeout: 6)
    shot(app, "labels-3-grid-variant")
  }

  /// The About block comes from labelgraph itself (after its sweep): Capitol Records has a Wikipedia
  /// intro. No preview file here.
  func testLabelAboutComesFromTheServer() throws {
    try XCTSkipIf(labelgraphArgs.isEmpty, "Set LABELGRAPH_URL (SSH tunnel to labelgraph).")
    let app = launch(["-playbackVolume", "0"] + labelgraphArgs)
    openLibrary(app)
    let labels = waitFor(element(app, "library.labels"))
    if !labels.isHittable { app.swipeUp() }
    labels.tap()
    let search = waitFor(app.textFields.firstMatch)
    search.tap()
    search.typeText("Capitol Records")
    let row = app.descendants(matching: .any).matching(identifier: "labels.row")
      .containing(NSPredicate(format: "label BEGINSWITH 'Capitol Records'")).firstMatch
    waitFor(row, timeout: 15).tap()
    waitFor(element(app, "label.about"), timeout: 20)
    XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Capitol Records, LLC'")).firstMatch.exists)
    let more = waitFor(element(app, "label.about.more"))
    more.tap()
    waitFor(app.links["From Wikipedia"], timeout: 5)
    shot(app, "about-server-capitol-expanded")
  }

  /// Design preview of the label About block (docs/labels-about.md): Feel It, Rhino and SST,
  /// collapsed and expanded, with text from LABEL_ABOUT_FIXTURE until labelgraph serves it.
  func testLabelAboutPreview() throws {
    try XCTSkipIf(labelgraphArgs.isEmpty, "Set LABELGRAPH_URL (SSH tunnel to labelgraph).")
    let fixture = ProcessInfo.processInfo.environment["LABEL_ABOUT_FIXTURE"] ?? ""
    try XCTSkipIf(fixture.isEmpty, "Set LABEL_ABOUT_FIXTURE (docs/mocks/label-about-fixture.json).")
    let app = launch(["-playbackVolume", "0", "-FLOLabelAboutFixture", fixture] + labelgraphArgs)
    openLibrary(app)
    let labels = waitFor(element(app, "library.labels"))
    if !labels.isHittable { app.swipeUp() }
    labels.tap()
    for (name, slug) in [("Feel It", "feelit"), ("Rhino", "rhino"), ("SST Records", "sst")] {
      let search = waitFor(app.textFields.firstMatch)
      search.tap()
      if let current = search.value as? String, !current.isEmpty, current != "Search" {
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
      }
      search.typeText(name)
      let row = app.descendants(matching: .any).matching(identifier: "labels.row")
        .containing(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
      waitFor(row, timeout: 15).tap()
      waitFor(element(app, "label.about"), timeout: 20)
      shot(app, "about-\(slug)-1-collapsed")
      let more = element(app, "label.about.more")
      if more.exists {
        more.tap()
        waitUntil("label == 'Less'", more, timeout: 5)
        shot(app, "about-\(slug)-2-expanded")
        app.swipeUp()
        shot(app, "about-\(slug)-3-expanded-scrolled")
      }
      app.navigationBars.buttons.firstMatch.tap()
    }
  }

  // MARK: Player

  /// The seek bar has a 44 pt touch area and seeks on a plain tap; the grab handle closes.
  func testSeekBarSeeksOnTapAndHandleCloses() throws {
    let app = launch(["-playbackVolume", "0"])
    assertOnline(app)
    let mini = element(app, "mini-player")
    try XCTSkipUnless(mini.waitForExistence(timeout: 10), "Nothing in the queue on flo-live.")
    mini.tap()
    let bar = waitFor(element(app, "player.seekBar"))
    XCTAssertGreaterThanOrEqual(bar.frame.height, 44, "seek bar touch area under 44 pt")

    // A tap 3 pt above the drawn line (it used to need a hit on a 20 pt strip).
    bar.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.1)).tap()
    waitUntil("value BEGINSWITH '8'", bar, timeout: 5)
    shot(app, "player-1-after-tap-at-80")
    bar.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.9)).tap()
    waitUntil("value BEGINSWITH '2'", bar, timeout: 5)

    waitFor(element(app, "player.close")).tap()
    // The collapsed player stays mounted (hidden, off screen), so check it can no longer be hit.
    waitUntil("hittable == false", bar, timeout: 5)
    shot(app, "player-2-after-handle-tap")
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
