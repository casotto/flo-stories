import XCTest

@testable import StoriesKit

final class StoryParserTests: XCTestCase {
  private let header = """
    ---
    id: s1
    title: A Story
    ---

    """

  private func body(_ text: String) throws -> [StoryBlock] {
    try StoryParser.parse(header + text).blocks
  }

  // MARK: Front matter

  func testFrontMatterAllFields() throws {
    let story = try StoryParser.parse(
      """
      ---
      id: best-albums-2026
      title: "The Best Albums: 2026"
      dek: 'Placeholder text; the music is yours.'
      date: 2026-12-13
      links:
        - https://example.com/list
        - story:other-story
      unknown: ignored
      ---
      Body.
      """)
    XCTAssertEqual(story.id, "best-albums-2026")
    XCTAssertEqual(story.title, "The Best Albums: 2026")
    XCTAssertEqual(story.dek, "Placeholder text; the music is yours.")
    XCTAssertEqual(story.links, ["https://example.com/list", "story:other-story"])
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC")!
    XCTAssertEqual(cal.dateComponents([.year, .month, .day], from: story.date!),
                   DateComponents(year: 2026, month: 12, day: 13))
    XCTAssertEqual(story.blocks, [.paragraph("Body.")])
  }

  func testFrontMatterInlineLinksAndOptionalFields() throws {
    let story = try StoryParser.parse("---\nid: x\ntitle: T\nlinks: [story:a, \"https://b\"]\n---\n")
    XCTAssertEqual(story.links, ["story:a", "https://b"])
    XCTAssertEqual(story.dek, "")
    XCTAssertNil(story.date)
    XCTAssertEqual(story.blocks, [])
  }

  func testFrontMatterErrors() {
    XCTAssertThrowsError(try StoryParser.parse("# No front matter")) {
      XCTAssertEqual($0 as? StoryParser.ParseError, .missingFrontMatter)
    }
    XCTAssertThrowsError(try StoryParser.parse("---\nid: x\ntitle: T\n")) {
      XCTAssertEqual($0 as? StoryParser.ParseError, .missingFrontMatter)
    }
    XCTAssertThrowsError(try StoryParser.parse("---\ntitle: T\n---\n")) {
      XCTAssertEqual($0 as? StoryParser.ParseError, .missingField("id"))
    }
    XCTAssertThrowsError(try StoryParser.parse("---\nid: x\n---\n")) {
      XCTAssertEqual($0 as? StoryParser.ParseError, .missingField("title"))
    }
  }

  // MARK: Body

  func testHeadingsAndParagraphs() throws {
    let blocks = try body(
      """
      # Top
      First line
      wraps here.

      ## Second level
      #not a heading

      ###### Six
      """)
    XCTAssertEqual(blocks, [
      .heading("Top"), .paragraph("First line wraps here."), .heading("Second level"),
      .paragraph("#not a heading"), .heading("Six"),
    ])
  }

  func testAlbumEmbedWithAwkwardValuesTakesFollowingParagraphs() throws {
    let blocks = try body(
      """
      Intro.

      ::album{artist="Dawuna" title="Love's Arp: do you love the color of the sky?" location="Baltimore, Maryland" bandcamp="https://dawuna.bandcamp.com/album/loves-arp?from=x"}
      First paragraph
      of the album.

      Second paragraph.

      ## Next
      After.
      """)
    XCTAssertEqual(blocks, [
      .paragraph("Intro."),
      .album(StoryAlbumRef(
        artist: "Dawuna", title: "Love's Arp: do you love the color of the sky?",
        location: "Baltimore, Maryland",
        bandcampURL: "https://dawuna.bandcamp.com/album/loves-arp?from=x",
        text: "First paragraph of the album.\n\nSecond paragraph.")),
      .heading("Next"), .paragraph("After."),
    ])
  }

  func testAlbumOptionalAttributesEscapesAndBackToBackEmbeds() throws {
    let blocks = try body(
      """
      ::album{  title="Say \\"Hi\\"" artist="A \\\\ B"   extra="ignored" }
      ::track{artist="L’Rain" album="fata morgana" title="What's it? (Part 2)"}
      """)
    XCTAssertEqual(blocks, [
      .album(StoryAlbumRef(artist: "A \\ B", title: "Say \"Hi\"", location: "", bandcampURL: "", text: "")),
      .track(StoryTrackRef(artist: "L’Rain", album: "fata morgana", title: "What's it? (Part 2)")),
    ])
  }

  func testTrackEmbedEndsAlbumText() throws {
    let blocks = try body(
      """
      ::album{artist="X" title="Y"}
      About Y.
      ::track{artist="X" album="Y" title="Z"}
      Standalone.
      """)
    XCTAssertEqual(blocks, [
      .album(StoryAlbumRef(artist: "X", title: "Y", location: "", bandcampURL: "", text: "About Y.")),
      .track(StoryTrackRef(artist: "X", album: "Y", title: "Z")),
      .paragraph("Standalone."),
    ])
  }

  func testMalformedEmbedsBecomeParagraphText() throws {
    let bad = [
      "::album{artist=\"X\" title=\"Y\"",  // no closing brace
      "::album{artist=\"X title=\"Y\"}",  // quote swallows the rest, then unterminated
      "::album{artist=\"X\"}",  // missing title
      "::album{artist=X title=\"Y\"}",  // unquoted value
      "::video{src=\"a\"}",  // unknown embed
      "::track{}",
      "::",
      "::{}",
      "::album{artist=\"\" title=\"Y\"}",  // empty required value
    ]
    for line in bad {
      let blocks = try body(line)
      XCTAssertEqual(blocks, [.paragraph(line)], line)
    }
  }

  // MARK: Story links

  func testStoryLinks() {
    let s = "See [the other one](story:other-id), [a web link](https://x.y) and [again](story:b)."
    XCTAssertEqual(StoryText.storyLinks(in: s).map(\.storyID), ["other-id", "b"])
    XCTAssertEqual(StoryText.storyLinks(in: s).first?.text, "the other one")
    XCTAssertEqual(
      StoryText.replacingStoryLinks(in: s),
      "See the other one, [a web link](https://x.y) and again.")
  }

  func testLinkedStoryIDsFromFrontMatterAndBody() throws {
    let story = try StoryParser.parse(
      """
      ---
      id: s
      title: T
      links:
        - story:a
        - https://x.y
      ---
      Go to [b](story:b) or [a](story:a).

      ::album{artist="X" title="Y"}
      Also [c](story:c).
      """)
    XCTAssertEqual(story.linkedStoryIDs, ["a", "b", "c"])
  }

  // MARK: Ids

  func testBlockIDsAreStableAndUnique() throws {
    let prefix = String(repeating: "Same forty-plus characters of opening text ", count: 2)
    let text = """
      ## Notes
      \(prefix)then one ending.

      \(prefix)then another ending.

      ::album{artist="Boards of Canada" title="Inferno"}
      ## Notes
      ::album{artist="Boards of Canada" title="Inferno"}
      Different text.
      """
    let a = try StoryParser.parse(header + text)
    let b = try StoryParser.parse(header + text)
    XCTAssertEqual(a.blockIDs, b.blockIDs)
    XCTAssertEqual(Set(a.blockIDs).count, a.blocks.count)
    XCTAssertEqual(a.blockIDs[3], "a:boardsofcanada/inferno")
    XCTAssertEqual(a.blockIDs[5], "a:boardsofcanada/inferno#2")
    XCTAssertEqual(a.blockIDs[4], a.blockIDs[0] + "#2")
    XCTAssertNotEqual(a.blockIDs[1], a.blockIDs[2])
    XCTAssertEqual(a.identifiedBlocks.map(\.id), a.blockIDs)
    // Known value: pins the hash so ids saved by older builds keep matching.
    XCTAssertEqual(StoryBlock.paragraph("Hello.").id, "p:" + StoryHash.fnv1a64Hex("Hello."))
    XCTAssertEqual(StoryHash.fnv1a64Hex(""), "cbf29ce484222325")
    XCTAssertEqual(StoryHash.fnv1a64Hex("a"), "af63dc4c8601ec8c")
    // Editing an album's text keeps its id.
    let edited = try StoryParser.parse(header + "::album{artist=\"Boards of Canada\" title=\"Inferno\"}\nNew words.")
    XCTAssertEqual(edited.blockIDs, ["a:boardsofcanada/inferno"])
  }

  func testCRLFLineEndings() throws {
    let story = try StoryParser.parse("---\r\nid: x\r\ntitle: T\r\n---\r\n# H\r\nP\r\n")
    XCTAssertEqual(story.blocks, [.heading("H"), .paragraph("P")])
  }

  // MARK: Bundled stories

  func testBundledStoryParsesWithAllLibraryAlbums() throws {
    let stories = StoryLibrary.stories
    let story = try XCTUnwrap(stories.first { $0.id == "best-albums-2026" })
    XCTAssertEqual(story.title, "The Best Albums of 2026")
    let albums = story.blocks.compactMap { b -> StoryAlbumRef? in
      if case .album(let r) = b { return r } else { return nil }
    }
    // 18 of the list's 20 albums are in the Navidrome library (Dawuna arrived after the
    // first count of 17); Memorials and Weird Nightmare are not.
    XCTAssertEqual(albums.count, 18)
    XCTAssertTrue(albums.allSatisfy { !$0.text.isEmpty && $0.bandcampURL.hasPrefix("https://") })
    XCTAssertFalse(albums.contains { $0.artist == "Memorials" || $0.artist == "Weird Nightmare" })
    XCTAssertTrue(story.blocks.contains(.track(StoryTrackRef(artist: "Boards of Canada", album: "Inferno", title: "Introit"))))
    XCTAssertEqual(Set(story.blockIDs).count, story.blocks.count)
    XCTAssertEqual(story.linkedStoryIDs, ["best-albums-2026"])
  }
}
