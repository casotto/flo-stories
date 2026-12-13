import Foundation

/// v0: one story built into the app. S5a replaces this with bundled Markdown.
public enum StoryLibrary {
  private static let lorem =
    "Lorem ipsum dolor sit amet, consectetur adipiscing elit. Integer posuere erat a ante "
    + "venenatis dapibus posuere velit aliquet. Vestibulum id ligula porta felis euismod semper. "
    + "Cras mattis consectetur purus sit amet fermentum. Donec ullamcorper nulla non metus auctor "
    + "fringilla, maecenas sed diam eget risus varius blandit sit amet non magna."

  public static let stories: [Story] = [
    Story(
      id: "best-albums-2026-sample",
      title: "The Best Albums of 2026",
      dek: "Sample story after Bandcamp Daily's year-end list. Placeholder text; the music is yours.",
      blocks: [
        .paragraph(lorem),
        .album(
          StoryAlbumRef(
            artist: "Erykah Badu", title: "Before the World Blows", location: "Dallas, Texas",
            bandcampURL: "https://controlfreaq.bandcamp.com/album/before-the-world-blows",
            text: lorem)),
        .album(
          StoryAlbumRef(
            artist: "Boards of Canada", title: "Inferno", location: "Scotland",
            bandcampURL: "https://boardsofcanada.bandcamp.com/album/inferno", text: lorem)),
        .album(
          StoryAlbumRef(
            artist: "Dawuna", title: "Love's Arp", location: "Philadelphia, Pennsylvania",
            bandcampURL: "https://dawuna.bandcamp.com/album/loves-arp", text: lorem)),
        .album(
          StoryAlbumRef(
            artist: "Dummy", title: "do you love the color of the sky?", location: "Los Angeles, California",
            bandcampURL: "https://notdummy.bandcamp.com/album/do-you-love-the-color-of-the-sky",
            text: lorem)),
        .album(
          StoryAlbumRef(
            artist: "Feeble Little Horse", title: "bitknot", location: "Pittsburgh, Pennsylvania",
            bandcampURL: "https://feeblelittlehorse.bandcamp.com/album/bitknot", text: lorem)),
      ])
  ]
}
