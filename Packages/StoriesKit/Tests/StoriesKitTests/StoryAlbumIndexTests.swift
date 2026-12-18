import XCTest

@testable import StoriesKit

private struct A: StoryResolvableAlbum, Equatable {
  let name: String
  let albumArtist: String
  let artist: String
}

/// The index replaces `StoryResolver.resolve` in the story reader, where it runs on
/// every redraw of every album card. It must answer exactly as the scan does.
final class StoryAlbumIndexTests: XCTestCase {
  private func ref(_ artist: String, _ title: String) -> StoryAlbumRef {
    StoryAlbumRef(artist: artist, title: title, location: "", bandcampURL: "", text: "")
  }

  private let library = [
    A(name: "Inferno", albumArtist: "Someone Else", artist: "Someone Else"),
    A(name: "Inferno", albumArtist: "Boards of Canada", artist: "Boards of Canada"),
    A(name: "bitknot", albumArtist: "Various", artist: "FLH"),
    A(name: "Love's Arp", albumArtist: "Dawuna", artist: "Dawuna"),
    A(name: "Björk Covers", albumArtist: "Various Artists", artist: "Sigur Rós"),
    A(name: "Twin", albumArtist: "A", artist: "A"),
    A(name: "Twin", albumArtist: "B", artist: "B"),
  ]

  private var refs: [StoryAlbumRef] {
    [
      ref("Boards of Canada", "Inferno"), ref("Nobody", "Inferno"),
      ref("Feeble Little Horse", "bitknot"), ref("DAWUNA", "loves arp"),
      ref("Sigur Ros", "Bjork Covers"), ref("C", "Twin"), ref("B", "Twin"),
      ref("Missing", "Not Here"),
    ]
  }

  func testIndexAnswersExactlyAsTheScan() {
    let index = StoryAlbumIndex(library)
    for r in refs {
      XCTAssertEqual(index.resolve(r), StoryResolver.resolve(r, in: library), "\(r.artist) – \(r.title)")
    }
  }

  func testIndexCases() {
    let index = StoryAlbumIndex(library)
    XCTAssertEqual(index.resolve(ref("Boards of Canada", "Inferno"))?.albumArtist, "Boards of Canada")
    XCTAssertNotNil(index.resolve(ref("Feeble Little Horse", "bitknot")), "single title match wins")
    XCTAssertNil(index.resolve(ref("C", "Twin")), "two title matches, no artist match")
    XCTAssertNil(index.resolve(ref("Missing", "Not Here")))
    XCTAssertNil(StoryAlbumIndex([A]()).resolve(ref("Dawuna", "Love's Arp")))
  }

  /// A 47-album story redrawn 100 times against a 20,000-album library: millions of
  /// folds with the scan, 4,700 lookups with the index.
  func testIndexStaysFastOnABigLibrary() {
    let big = (0..<20_000).map { A(name: "Album \($0)", albumArtist: "Artist \($0 % 900)", artist: "Artist \($0 % 900)") }
    let story = (0..<47).map { ref("Artist \(($0 * 401) % 900)", "Album \($0 * 401)") }
    let index = StoryAlbumIndex(big)
    let start = Date()
    var found = 0
    for _ in 0..<100 { for r in story where index.resolve(r) != nil { found += 1 } }
    XCTAssertEqual(found, 4_700)
    XCTAssertLessThan(Date().timeIntervalSince(start), 1.0)
  }
}
