import Foundation
import XCTest

@testable import StoriesKit

final class StoryLinkPolicyTests: XCTestCase {
  func testBandcampAllowlist() {
    XCTAssertNotNil(StoryLinkPolicy.bandcampURL("https://bandcamp.com/album/x"))
    XCTAssertNotNil(StoryLinkPolicy.bandcampURL("https://boardsofcanada.bandcamp.com/album/inferno"))
    XCTAssertNotNil(StoryLinkPolicy.bandcampURL("HTTPS://Artist.Bandcamp.com/"))
    XCTAssertNil(StoryLinkPolicy.bandcampURL("http://artist.bandcamp.com/album/x"))
    XCTAssertNil(StoryLinkPolicy.bandcampURL("https://evil.com/bandcamp.com"))
    XCTAssertNil(StoryLinkPolicy.bandcampURL("https://bandcamp.com.evil.com/"))
    XCTAssertNil(StoryLinkPolicy.bandcampURL("https://notbandcamp.com/"))
    XCTAssertNil(StoryLinkPolicy.bandcampURL("https://bandcamp.com@evil.com/"))
    XCTAssertNil(StoryLinkPolicy.bandcampURL("javascript:alert(1)"))
    XCTAssertNil(StoryLinkPolicy.bandcampURL("spotify://album/x"))
    XCTAssertNil(StoryLinkPolicy.bandcampURL(""))
  }

  func testInlineSchemes() {
    XCTAssertTrue(StoryLinkPolicy.isAllowedInline(URL(string: "https://example.com/a")!))
    XCTAssertTrue(StoryLinkPolicy.isAllowedInline(URL(string: "HTTPS://Example.com/a")!))
    for bad in [
      "http://example.com", "tel:+391234", "mailto:a@b.c", "javascript:alert(1)",
      "JavaScript:alert(1)", "data:text/html,x", "file:///etc/passwd", "spotify:album:1",
      "flo://play", "https:nohost", "https:evil", "https://user:pw@example.com",
      "story:x", "STORY:x", "Story:x", "story://evil", "story:",
    ] {
      XCTAssertFalse(StoryLinkPolicy.isAllowedInline(URL(string: bad)!), bad)
      XCTAssertFalse(StoryLinkPolicy.systemMayOpen(URL(string: bad)!), bad)
    }
    // A leading space is not a valid URL at all; if some parser trims it, the result is
    // judged like any other https URL.
    if let spaced = URL(string: " https://example.com") {
      XCTAssertEqual(StoryLinkPolicy.isAllowedInline(spaced), spaced.scheme == "https")
    }
  }

  func testStoryLinksInAnySpellingRenderAsPlainText() {
    let md = "[a](story:x) [b](STORY:x) [c](story://evil) [d](Story:y) [e]( https://ok.com)"
    let a = StoryLinkPolicy.attributed(markdown: md)
    XCTAssertTrue(links(a).allSatisfy { $0.lowercased().hasPrefix("https://") }, "\(links(a))")
    XCTAssertFalse(links(a).contains { $0.lowercased().contains("story") })
    XCTAssertTrue(String(a.characters).hasPrefix("a b c d"))
  }

  func testBandcampLeadingSpaceIsTrimmedToACleanURL() {
    XCTAssertEqual(
      StoryLinkPolicy.bandcampURL(" https://artist.bandcamp.com/album/x")?.absoluteString,
      "https://artist.bandcamp.com/album/x")
    XCTAssertNil(StoryLinkPolicy.bandcampURL("https:artist.bandcamp.com"))
    XCTAssertNil(StoryLinkPolicy.bandcampURL("story://artist.bandcamp.com"))
  }

  private func links(_ a: AttributedString) -> [String] {
    a.runs.compactMap { $0.link?.absoluteString }
  }

  func testAttributedKeepsHttpsAndStripsTheRestAsPlainText() {
    let md =
      "See [site](https://example.com), [call](tel:123), [plain](http://x.com), "
      + "[app](flo://x), [js](javascript:alert(1)) and [next](story:other)."
    let a = StoryLinkPolicy.attributed(markdown: md)
    XCTAssertEqual(links(a), ["https://example.com"])  // story: is plain text too
    XCTAssertEqual(
      String(a.characters), "See site, call, plain, app, js and next.")
  }

  func testAutolinksAreFilteredToo() {
    let a = StoryLinkPolicy.attributed(markdown: "<http://x.com> and <https://ok.com>")
    XCTAssertFalse(links(a).contains { $0.hasPrefix("http:") })
  }

  func testBundledStoryLinksPassThePolicy() {
    for story in StoryLibrary.stories {
      for block in story.blocks {
        if case .album(let ref) = block, !ref.bandcampURL.isEmpty {
          XCTAssertNotNil(StoryLinkPolicy.bandcampURL(ref.bandcampURL), ref.bandcampURL)
        }
      }
    }
  }
}

final class StoryFeedServerURLTests: XCTestCase {
  func testUnencryptedFlag() {
    XCTAssertTrue(StoryFeed.isUnencrypted("http://192.168.1.10:3567"))
    XCTAssertFalse(StoryFeed.isUnencrypted("https://tower.taild152e4.ts.net:3568"))
    XCTAssertFalse(StoryFeed.isUnencrypted("garbage"))
  }
}
