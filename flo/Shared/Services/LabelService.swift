//
//  LabelService.swift
//  flo
//
//  Record labels come from labelgraph, a read-only service on the tower
//  (projects/labelgraph): MusicBrainz labels for every album that has a
//  MusicBrainz release ID. Tailnet only. Design: docs/labels-design.md.
//

import Foundation

struct LabelRef: Codable, Hashable, Identifiable {
  let id: String
  let name: String
  let type: String?
  let catno: String
}

struct LabelInfo: Codable {
  let id: String
  let name: String
  let type: String?
  let country: String?
  let begin: String?
  let end: String?
  let discogsId: String?
  /// Text about the label, fetched and cached by labelgraph (Wikipedia, MusicBrainz,
  /// Bandcamp, Discogs). Older servers don't send it.
  var about: LabelAbout? = nil
}

/// A label's "About" block. `text` is plain text (paragraphs split by blank lines);
/// `notes` is an optional second text from another source (e.g. a MusicBrainz annotation).
struct LabelAbout: Codable, Hashable {
  struct Link: Codable, Hashable {
    let kind: String
    let url: String
  }
  let text: String
  let source: String
  let sourceUrl: String?
  var notes: String? = nil
  var notesSource: String? = nil
  var notesSourceUrl: String? = nil
  var links: [Link]? = nil
}

struct LabelAlbum: Codable, Identifiable {
  let ndId: String
  let name: String
  let artist: String
  let year: Int?
  let catno: String
  /// A loose track: Navidrome lists it as an album, but it is one or a few tracks borrowed into
  /// a compilation folder. Older servers don't send it.
  var loose: Bool? = nil
  var id: String { ndId }
  var isLoose: Bool { loose ?? false }
}

struct LabelRosterEntry: Codable, Identifiable {
  let artist: String
  let albums: Int
  var id: String { artist }
}

struct LabelRelation: Codable, Identifiable {
  let otherId: String
  let otherName: String?
  let type: String
  let direction: String
  var id: String { otherId + type + direction }
}

/// One row of `GET /labels`: a label and how much of it you own. Hidden labels
/// (distributors) are left out by the server.
struct LabelSummary: Codable, Hashable, Identifiable {
  let id: String
  let name: String
  let type: String?
  let albums: Int
  let artists: Int
  var looseTracks: Int? = nil
}

struct LabelPage: Codable {
  let label: LabelInfo
  let albums: [LabelAlbum]
  let roster: [LabelRosterEntry]
  let relations: [LabelRelation]
}

enum LabelServiceError: Error {
  case notFound
  case badURL
}

final class LabelService {
  static let shared = LabelService()
  static let defaultBaseURL = "https://tower.taild152e4.ts.net:5226"

  /// `-labelgraphURL http://127.0.0.1:5225` as a launch argument overrides it too
  /// (UserDefaults argument domain), which is how the simulator reaches it through an SSH tunnel.
  var baseURL: String {
    let stored = UserDefaults.standard.string(forKey: UserDefaultsKeys.labelgraphURL) ?? ""
    let trimmed = stored.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? Self.defaultBaseURL : trimmed
  }

  private let session: URLSession
  private let decoder: JSONDecoder = {
    let d = JSONDecoder()
    d.keyDecodingStrategy = .convertFromSnakeCase
    return d
  }()
  private let lock = NSLock()
  private var albumCache: [String: [LabelRef]] = [:]
  private var listCache: [LabelSummary]?

  private var isMock: Bool { ProcessInfo.processInfo.arguments.contains("-UITestMockLabels") }

  init(session: URLSession? = nil) {
    if let session {
      self.session = session
    } else {
      let config = URLSessionConfiguration.default
      config.timeoutIntervalForRequest = 8
      self.session = URLSession(configuration: config)
    }
  }

  func labels(forAlbum albumId: String) async throws -> [LabelRef] {
    if isMock { return MockLabels.albumLabels }
    if let cached = lock.withLock({ albumCache[albumId] }) { return cached }
    let refs: [LabelRef] = try await get("/albums/\(escape(albumId))/labels")
    lock.withLock { albumCache[albumId] = refs }
    return refs
  }

  /// Every label with at least one album in the library, most albums first.
  func allLabels() async throws -> [LabelSummary] {
    if isMock { return MockLabels.list }
    if let cached = lock.withLock({ listCache }) { return cached }
    let list: [LabelSummary] = try await get("/labels")
    lock.withLock { listCache = list }
    return list
  }

  func forgetLabelList() { lock.withLock { listCache = nil } }

  func label(id: String) async throws -> LabelPage {
    if isMock { return MockLabels.page }
    let page: LabelPage = try await get("/labels/\(escape(id))")
    #if DEBUG
      // `-FLOLabelAboutFixture <path>`: a JSON file {labelId: LabelAbout} that fills in the
      // About block before labelgraph serves it (design preview, docs/labels-about.md).
      if page.label.about == nil,
        let path = UserDefaults.standard.string(forKey: "FLOLabelAboutFixture"),
        let data = FileManager.default.contents(atPath: path),
        let fixture = try? JSONDecoder().decode([String: LabelAbout].self, from: data),
        let about = fixture[id]
      {
        var label = page.label
        label.about = about
        return LabelPage(label: label, albums: page.albums, roster: page.roster, relations: page.relations)
      }
    #endif
    return page
  }

  private func escape(_ s: String) -> String {
    s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? s
  }

  private func get<T: Decodable>(_ path: String) async throws -> T {
    guard let url = URL(string: baseURL + path) else { throw LabelServiceError.badURL }
    let (data, response) = try await session.data(from: url)
    if let http = response as? HTTPURLResponse, http.statusCode == 404 { throw LabelServiceError.notFound }
    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
      throw URLError(.badServerResponse)
    }
    return try decoder.decode(T.self, from: data)
  }
}

/// Canned data for UI tests and screenshots (`-UITestMockLabels`).
enum MockLabels {
  static let list = [
    LabelSummary(id: "mock-warp", name: "Warp", type: "Original Production", albums: 12, artists: 9),
    LabelSummary(id: "mock-rhino", name: "Rhino", type: "Imprint", albums: 36, artists: 28),
    LabelSummary(id: "mock-dischord", name: "Dischord Records", type: "Original Production", albums: 25, artists: 15),
    LabelSummary(id: "mock-4ad", name: "4AD", type: "Original Production", albums: 1, artists: 1),
  ]
  static let albumLabels = [LabelRef(id: "mock-warp", name: "Warp", type: "Original Production", catno: "WARP21")]
  static let page = LabelPage(
    label: LabelInfo(
      id: "mock-warp", name: "Warp", type: "Original Production", country: "GB", begin: "1989", end: nil,
      discogsId: "23528"),
    albums: [
      LabelAlbum(ndId: "mock-1", name: "Artificial Intelligence", artist: "Various Artists", year: 1992, catno: "WARP6"),
      LabelAlbum(ndId: "mock-2", name: "Selected Ambient Works 85-92", artist: "Aphex Twin", year: 1992, catno: "WARP21"),
      LabelAlbum(ndId: "mock-3", name: "Music Has the Right to Children", artist: "Boards of Canada", year: 1998, catno: "WARP55"),
      LabelAlbum(ndId: "mock-4", name: "Windowlicker", artist: "Aphex Twin", year: 1999, catno: "WAP105", loose: true),
      LabelAlbum(ndId: "mock-4", name: "Tender Buttons", artist: "Broadcast", year: 2005, catno: "WARP135"),
    ],
    roster: [
      LabelRosterEntry(artist: "Aphex Twin", albums: 1),
      LabelRosterEntry(artist: "Boards of Canada", albums: 1),
      LabelRosterEntry(artist: "Broadcast", albums: 1),
      LabelRosterEntry(artist: "Various Artists", albums: 1),
    ],
    relations: [LabelRelation(otherId: "mock-arcola", otherName: "Arcola", type: "imprint", direction: "backward")]
  )
}
