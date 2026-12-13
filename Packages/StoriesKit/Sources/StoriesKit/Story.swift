import Foundation

public struct Story: Identifiable, Hashable {
  public let id: String
  public let title: String
  public let dek: String
  public let blocks: [StoryBlock]

  public init(id: String, title: String, dek: String, blocks: [StoryBlock]) {
    self.id = id
    self.title = title
    self.dek = dek
    self.blocks = blocks
  }
}

public enum StoryBlock: Identifiable, Hashable {
  case heading(String)
  case paragraph(String)
  case album(StoryAlbumRef)

  public var id: String {
    switch self {
    case .heading(let s): return "h:" + s
    case .paragraph(let s): return "p:" + String(s.prefix(40))
    case .album(let ref): return "a:" + ref.artist + "/" + ref.title
    }
  }
}

public struct StoryAlbumRef: Hashable {
  public let artist: String
  public let title: String
  public let location: String
  public let bandcampURL: String
  public let text: String

  public init(artist: String, title: String, location: String, bandcampURL: String, text: String) {
    self.artist = artist
    self.title = title
    self.location = location
    self.bandcampURL = bandcampURL
    self.text = text
  }
}
