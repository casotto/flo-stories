import Foundation
import XCTest

@testable import StoriesKit

/// A fake stories server behind URLProtocol: `files[id]` is the Markdown, `mtime[id]` the
/// index `updatedAt`. ETags are derived from content; If-None-Match gets a 304.
final class FakeStoriesServer: @unchecked Sendable {
  var files: [String: String] = [:]
  var mtime: [String: String] = [:]
  var down = false
  private(set) var requests: [(path: String, ifNoneMatch: String?, status: Int)] = []
  private let lock = NSLock()

  func handle(_ request: URLRequest) throws -> (HTTPURLResponse, Data) {
    lock.lock()
    defer { lock.unlock() }
    if down { throw URLError(.cannotConnectToHost) }
    let path = request.url!.path
    let inm = request.value(forHTTPHeaderField: "If-None-Match")
    var body: Data
    if path == "/stories" {
      let index = files.keys.sorted().map {
        StoryIndexEntry(id: $0, title: $0, updatedAt: mtime[$0] ?? "2026-12-13T00:00:00.000Z")
      }
      body = try JSONEncoder().encode(index)
    } else if path.hasPrefix("/stories/"), path.hasSuffix(".md"),
      let text = files[String(path.dropFirst("/stories/".count).dropLast(3))]
    {
      body = Data(text.utf8)
    } else {
      requests.append((path, inm, 404))
      return (HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
    }
    let etag = "\"\(StoryHash.fnv1a64Hex(String(decoding: body, as: UTF8.self)))\""
    let status = inm == etag ? 304 : 200
    if status == 304 { body = Data() }
    requests.append((path, inm, status))
    let resp = HTTPURLResponse(
      url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
      headerFields: ["ETag": etag, "Cache-Control": "no-cache"])!
    return (resp, body)
  }

  func clearLog() {
    lock.lock()
    requests = []
    lock.unlock()
  }
}

final class StubProtocol: URLProtocol {
  nonisolated(unsafe) static var server: FakeStoriesServer?

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    do {
      let (resp, data) = try Self.server!.handle(request)
      client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(self, didLoad: data)
      client?.urlProtocolDidFinishLoading(self)
    } catch {
      client?.urlProtocol(self, didFailWithError: error)
    }
  }
  override func stopLoading() {}
}

func storyMarkdown(id: String, title: String, date: String = "2026-12-01") -> String {
  """
  ---
  id: \(id)
  title: \(title)
  dek: About \(title)
  date: \(date)
  ---
  Intro to \(title).

  ::album{artist="Boards of Canada" title="Inferno"}
  Words.
  """
}

final class StorySyncTests: XCTestCase {
  var server: FakeStoriesServer!
  var cache: StoryCache!
  var syncer: StorySyncer!
  var dir: URL!

  override func setUp() {
    server = FakeStoriesServer()
    StubProtocol.server = server
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubProtocol.self]
    dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("storysync-\(UUID().uuidString)", isDirectory: true)
    cache = StoryCache(directory: dir)
    syncer = StorySyncer(
      baseURL: URL(string: "http://stories.test:3567")!, cache: cache,
      session: URLSession(configuration: config))
  }

  override func tearDown() {
    try? FileManager.default.removeItem(at: dir)
  }

  private func ids(_ stories: [Story]) -> [String] { stories.map(\.id).sorted() }

  func testFreshFetchDownloadsEverything() async {
    server.files = ["a": storyMarkdown(id: "a", title: "A"), "b": storyMarkdown(id: "b", title: "B")]
    let report = await syncer.sync()
    XCTAssertEqual(report.outcome, .synced)
    XCTAssertEqual(report.downloaded.sorted(), ["a", "b"])
    XCTAssertNotNil(report.lastSync)
    XCTAssertEqual(ids(cache.stories()), ["a", "b"])
    XCTAssertEqual(cache.stories().first { $0.id == "a" }?.title, "A")
    // Files really are on disk.
    XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("a.md").path))
  }

  func testUnchangedIndexGets304AndNoStoryRequests() async {
    server.files = ["a": storyMarkdown(id: "a", title: "A")]
    _ = await syncer.sync()
    server.clearLog()
    let report = await syncer.sync()
    XCTAssertEqual(report.outcome, .synced)
    XCTAssertEqual(report.downloaded, [])
    XCTAssertEqual(server.requests.map(\.path), ["/stories"])
    XCTAssertEqual(server.requests.first?.status, 304)
    XCTAssertNotNil(server.requests.first?.ifNoneMatch)
    XCTAssertEqual(ids(cache.stories()), ["a"])
  }

  func testChangedStoryIsRedownloadedOthersAreNot() async {
    server.files = ["a": storyMarkdown(id: "a", title: "A"), "b": storyMarkdown(id: "b", title: "B")]
    _ = await syncer.sync()
    server.clearLog()
    server.files["a"] = storyMarkdown(id: "a", title: "A, edited")
    server.mtime["a"] = "2026-12-14T10:00:00.000Z"
    let report = await syncer.sync()
    XCTAssertEqual(report.downloaded, ["a"])
    XCTAssertEqual(server.requests.map(\.path), ["/stories", "/stories/a.md"])
    // The story request was conditional on the old ETag, and got the new body.
    XCTAssertNotNil(server.requests[1].ifNoneMatch)
    XCTAssertEqual(server.requests[1].status, 200)
    XCTAssertEqual(cache.stories().first { $0.id == "a" }?.title, "A, edited")
  }

  func testTouchedButIdenticalStoryGets304() async {
    server.files = ["a": storyMarkdown(id: "a", title: "A")]
    _ = await syncer.sync()
    server.clearLog()
    server.mtime["a"] = "2026-12-14T10:00:00.000Z"  // mtime changed, content did not
    let report = await syncer.sync()
    XCTAssertEqual(report.downloaded, [])
    XCTAssertEqual(server.requests.last?.path, "/stories/a.md")
    XCTAssertEqual(server.requests.last?.status, 304)
    XCTAssertEqual(cache.loadManifest().entries["a"]?.updatedAt, "2026-12-14T10:00:00.000Z")
    // Next sync is fully cached again.
    server.clearLog()
    _ = await syncer.sync()
    XCTAssertEqual(server.requests.map(\.status), [304])
  }

  func testStoryDeletedOnServerIsRemovedFromCache() async {
    server.files = ["a": storyMarkdown(id: "a", title: "A"), "b": storyMarkdown(id: "b", title: "B")]
    _ = await syncer.sync()
    server.files["b"] = nil
    let report = await syncer.sync()
    XCTAssertEqual(report.removed, ["b"])
    XCTAssertEqual(ids(cache.stories()), ["a"])
    XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("b.md").path))
    XCTAssertNil(cache.loadManifest().entries["b"])
  }

  func testOfflineKeepsCacheAndReportsOffline() async {
    server.files = ["a": storyMarkdown(id: "a", title: "A")]
    let first = await syncer.sync()
    server.down = true
    let report = await syncer.sync()
    guard case .offline = report.outcome else { return XCTFail("expected offline, got \(report.outcome)") }
    // Manifest dates are stored with second precision.
    XCTAssertEqual(
      report.lastSync!.timeIntervalSince1970, first.lastSync!.timeIntervalSince1970, accuracy: 1)
    XCTAssertEqual(ids(cache.stories()), ["a"])
    XCTAssertEqual(ids(StoryCatalog.merge(cached: cache.stories(), bundled: StoryLibrary.stories)), ["a"])
  }

  func testEmptyCacheFallsBackToBundled() async {
    server.down = true
    let report = await syncer.sync()
    guard case .offline = report.outcome else { return XCTFail("expected offline") }
    XCTAssertNil(report.lastSync)
    XCTAssertEqual(cache.stories(), [])
    let shown = StoryCatalog.merge(cached: cache.stories(), bundled: StoryLibrary.stories)
    XCTAssertEqual(shown.map(\.id), ["best-albums-2026"])
  }

  func testServerStoriesReplaceBundled() {
    let server = try! StoryParser.parse(storyMarkdown(id: "x", title: "X"))
    XCTAssertEqual(StoryCatalog.merge(cached: [server], bundled: StoryLibrary.stories).map(\.id), ["x"])
  }

  func testBadMarkdownIsSkippedAndGoodVersionKept() async {
    server.files = ["a": storyMarkdown(id: "a", title: "A"), "bad": "no front matter here"]
    let report = await syncer.sync()
    XCTAssertEqual(report.outcome, .synced)
    XCTAssertEqual(report.downloaded, ["a"])
    XCTAssertEqual(report.skipped, ["bad"])
    XCTAssertEqual(ids(cache.stories()), ["a"])
    XCTAssertNil(cache.markdown(for: "bad"))

    // A later broken edit of a good story keeps the cached good version...
    server.files["bad"] = nil
    server.files["a"] = "---\ntitle: missing id\n---\n"
    server.mtime["a"] = "2026-12-14T10:00:00.000Z"
    let second = await syncer.sync()
    XCTAssertEqual(second.skipped, ["a"])
    XCTAssertEqual(cache.stories().first?.title, "A")
    // ...and is retried (index not answered with 304) once fixed.
    server.files["a"] = storyMarkdown(id: "a", title: "A fixed")
    server.mtime["a"] = "2026-12-14T11:00:00.000Z"
    let third = await syncer.sync()
    XCTAssertEqual(third.downloaded, ["a"])
    XCTAssertEqual(cache.stories().first?.title, "A fixed")
  }

  func testStoryWhoseFrontMatterIDDiffersFromFileNameIsSkipped() async {
    // Two files claiming the same front matter id would give the list duplicate ids.
    server.files = ["a": storyMarkdown(id: "a", title: "A"), "b": storyMarkdown(id: "a", title: "Impostor")]
    let report = await syncer.sync()
    XCTAssertEqual(report.downloaded, ["a"])
    XCTAssertEqual(report.skipped, ["b"])
    XCTAssertEqual(cache.stories().map(\.title), ["A"])
  }

  func testSkippedStoryIsRetriedEvenIfIndexUnchanged() async {
    server.files = ["a": "broken"]
    _ = await syncer.sync()
    XCTAssertNil(cache.loadManifest().indexETag)
    server.clearLog()
    _ = await syncer.sync()
    XCTAssertEqual(server.requests.map(\.path), ["/stories", "/stories/a.md"])
  }

  func testDeletedCacheFileIsRefetched() async {
    server.files = ["a": storyMarkdown(id: "a", title: "A")]
    _ = await syncer.sync()
    try? FileManager.default.removeItem(at: dir.appendingPathComponent("a.md"))
    server.clearLog()
    let report = await syncer.sync()
    XCTAssertEqual(report.downloaded, ["a"])
    XCTAssertNil(server.requests[0].ifNoneMatch)
    XCTAssertEqual(ids(cache.stories()), ["a"])
  }

  func testInvalidIDsAreIgnored() async {
    server.files = ["a": storyMarkdown(id: "a", title: "A"), "../evil": storyMarkdown(id: "e", title: "E")]
    let report = await syncer.sync()
    XCTAssertEqual(report.downloaded, ["a"])
    XCTAssertFalse(StoryIndexEntry.isValidID("../evil"))
    XCTAssertFalse(StoryIndexEntry.isValidID("A"))
    XCTAssertTrue(StoryIndexEntry.isValidID("best-albums-2026"))
  }

  func testBadIndexIsOffline() async {
    // A 404 on the index (wrong URL pointing at another server) must not wipe the cache.
    server.files = ["a": storyMarkdown(id: "a", title: "A")]
    _ = await syncer.sync()
    let other = StorySyncer(
      baseURL: URL(string: "http://stories.test:3567/nope")!, cache: cache, session: syncer.session)
    let report = await other.sync()
    guard case .offline = report.outcome else { return XCTFail("expected offline") }
    XCTAssertEqual(ids(cache.stories()), ["a"])
  }

  func testBaseURLParsing() {
    XCTAssertEqual(
      StorySyncer.baseURL(from: " http://192.168.1.10:3567/ ")?.absoluteString, "http://192.168.1.10:3567")
    XCTAssertEqual(
      StorySyncer.baseURL(from: "https://tower.taild152e4.ts.net:3568")?.appendingPathComponent("stories")
        .absoluteString,
      "https://tower.taild152e4.ts.net:3568/stories")
    XCTAssertNil(StorySyncer.baseURL(from: "tower:3567"))
    XCTAssertNil(StorySyncer.baseURL(from: ""))
    XCTAssertNil(StorySyncer.baseURL(from: "ftp://x"))
  }

  @MainActor
  func testFeedShowsBundledThenSyncedThenOffline() async {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubProtocol.self]
    let defaults = UserDefaults(suiteName: "storyfeed-\(UUID().uuidString)")!
    defaults.set("http://stories.test:3567", forKey: StoryFeed.serverURLKey)
    let feed = StoryFeed(
      cache: cache, bundled: StoryLibrary.stories, session: URLSession(configuration: config),
      defaults: defaults)
    XCTAssertEqual(feed.stories.map(\.id), ["best-albums-2026"])

    server.files = ["a": storyMarkdown(id: "a", title: "A")]
    await feed.refreshAndWait()
    XCTAssertEqual(feed.stories.map(\.id), ["a"])
    guard case .updated(_, let changes) = feed.status else { return XCTFail("\(feed.status)") }
    XCTAssertEqual(changes, 1)

    defaults.set("http://nowhere.test:1", forKey: StoryFeed.serverURLKey)
    server.down = true
    await feed.refreshAndWait()
    XCTAssertEqual(feed.stories.map(\.id), ["a"])
    guard case .offline(_, let last) = feed.status else { return XCTFail("\(feed.status)") }
    XCTAssertNotNil(last)
  }
}
