import XCTest

@testable import StoriesKit

private struct A: StoryResolvableAlbum {
  let name: String
  let albumArtist: String
  let artist: String
}

final class StoryResolverTests: XCTestCase {
  private func ref(_ artist: String, _ title: String) -> StoryAlbumRef {
    StoryAlbumRef(artist: artist, title: title, location: "", bandcampURL: "", text: "")
  }

  func testFoldStripsCaseDiacriticsAndPunctuation() {
    XCTAssertEqual(StoryResolver.fold("Love's Arp"), "lovesarp")
    XCTAssertEqual(StoryResolver.fold("do you love the color of the sky?"), "doyoulovethecolorofthesky")
    XCTAssertEqual(StoryResolver.fold("Björk"), "bjork")
  }

  func testResolvesByTitleAndArtist() {
    let albums = [
      A(name: "Inferno", albumArtist: "Someone Else", artist: "Someone Else"),
      A(name: "Inferno", albumArtist: "Boards of Canada", artist: "Boards of Canada"),
    ]
    XCTAssertEqual(StoryResolver.resolve(ref("Boards of Canada", "Inferno"), in: albums)?.albumArtist, "Boards of Canada")
  }

  func testSingleTitleMatchWinsWhenArtistDiffers() {
    let albums = [A(name: "bitknot", albumArtist: "Various", artist: "FLH")]
    XCTAssertNotNil(StoryResolver.resolve(ref("Feeble Little Horse", "bitknot"), in: albums))
  }

  func testMissingAlbumIsNil() {
    XCTAssertNil(StoryResolver.resolve(ref("Dawuna", "Love's Arp"), in: [A]()))
  }
}
