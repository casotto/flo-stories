import Foundation

/// One entry of the stories server's `GET /stories` index.
public struct StoryIndexEntry: Codable, Equatable, Sendable {
  public let id: String
  public let title: String
  public let dek: String?
  public let date: String?
  /// File mtime on the server, ISO-8601. Compared as an opaque string.
  public let updatedAt: String

  public init(id: String, title: String, dek: String? = nil, date: String? = nil, updatedAt: String) {
    self.id = id
    self.title = title
    self.dek = dek
    self.date = date
    self.updatedAt = updatedAt
  }

  /// Ids are `[a-z0-9-]` slugs. Anything else is ignored, so an id can never
  /// escape the cache directory.
  public static func isValidID(_ id: String) -> Bool {
    !id.isEmpty && id.count <= 128
      && id.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" }
  }
}

/// Stories downloaded from the server, cached on disk: `<dir>/<id>.md` plus
/// `<dir>/manifest.json` (per-story `updatedAt` and ETag, the index ETag, last sync time).
/// Only Markdown that parsed is ever written, so every cached file is readable.
public final class StoryCache: @unchecked Sendable {
  public struct Entry: Codable, Equatable, Sendable {
    public var updatedAt: String
    public var etag: String?
  }

  public struct Manifest: Codable, Equatable, Sendable {
    public var indexETag: String?
    public var entries: [String: Entry] = [:]
    public var lastSync: Date?
  }

  public let directory: URL
  private let fm = FileManager.default
  private let lock = NSLock()

  public init(directory: URL) {
    self.directory = directory
  }

  /// `Application Support/Stories` of the running app.
  public static func defaultDirectory() -> URL {
    let base =
      (try? FileManager.default.url(
        for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
      ?? FileManager.default.temporaryDirectory
    return base.appendingPathComponent("Stories", isDirectory: true)
  }

  private var manifestURL: URL { directory.appendingPathComponent("manifest.json") }
  func fileURL(_ id: String) -> URL { directory.appendingPathComponent(id + ".md") }

  public func loadManifest() -> Manifest {
    lock.lock()
    defer { lock.unlock() }
    guard let data = try? Data(contentsOf: manifestURL),
      let m = try? Self.decoder.decode(Manifest.self, from: data)
    else { return Manifest() }
    return m
  }

  public func saveManifest(_ m: Manifest) throws {
    lock.lock()
    defer { lock.unlock() }
    try ensureDirectory()
    try Self.encoder.encode(m).write(to: manifestURL, options: .atomic)
  }

  public func markdown(for id: String) -> String? {
    guard StoryIndexEntry.isValidID(id) else { return nil }
    return try? String(contentsOf: fileURL(id), encoding: .utf8)
  }

  public func write(_ markdown: String, for id: String) throws {
    guard StoryIndexEntry.isValidID(id) else { return }
    try ensureDirectory()
    try Data(markdown.utf8).write(to: fileURL(id), options: .atomic)
  }

  public func remove(_ id: String) {
    guard StoryIndexEntry.isValidID(id) else { return }
    try? fm.removeItem(at: fileURL(id))
  }

  /// Every story in the manifest whose file is present and parses. Unsorted.
  public func stories() -> [Story] {
    loadManifest().entries.keys.compactMap { id in
      markdown(for: id).flatMap { try? StoryParser.parse($0) }
    }
  }

  private func ensureDirectory() throws {
    try fm.createDirectory(at: directory, withIntermediateDirectories: true)
  }

  private static let encoder: JSONEncoder = {
    let e = JSONEncoder()
    e.outputFormatting = [.prettyPrinted, .sortedKeys]
    e.dateEncodingStrategy = .iso8601
    return e
  }()
  private static let decoder: JSONDecoder = {
    let d = JSONDecoder()
    d.dateDecodingStrategy = .iso8601
    return d
  }()
}

/// What one sync did.
public struct StorySyncReport: Equatable, Sendable {
  public enum Outcome: Equatable, Sendable {
    /// The server answered; the cache now matches its index (minus skipped stories).
    case synced
    /// The server could not be reached or answered badly; the cache is untouched.
    case offline(String)
  }

  public var outcome: Outcome
  public var downloaded: [String] = []
  public var removed: [String] = []
  /// Ids whose Markdown did not parse (or failed to download). A previously cached
  /// good version of the same story is kept.
  public var skipped: [String] = []
  public var lastSync: Date?
}

/// Pulls the index from the stories server, downloads what changed, prunes what
/// the server no longer lists. Never throws: a failure is reported as `.offline`.
public struct StorySyncer: Sendable {
  public let baseURL: URL
  public let cache: StoryCache
  public let session: URLSession
  public var timeout: TimeInterval = 10

  public init(baseURL: URL, cache: StoryCache, session: URLSession = .shared) {
    self.baseURL = baseURL
    self.cache = cache
    self.session = session
  }

  /// `http://host:port` or `http://host:port/`; nil for anything that is not http(s).
  public static func baseURL(from string: String) -> URL? {
    var s = string.trimmingCharacters(in: .whitespacesAndNewlines)
    while s.hasSuffix("/") { s.removeLast() }
    guard let url = URL(string: s), let scheme = url.scheme?.lowercased(),
      scheme == "http" || scheme == "https", url.host != nil
    else { return nil }
    return url
  }

  public func sync(now: Date = Date()) async -> StorySyncReport {
    var manifest = cache.loadManifest()
    var report = StorySyncReport(outcome: .synced, lastSync: manifest.lastSync)

    // 1. Index, conditional on its ETag (only when every listed file is still on disk).
    let filesPresent = manifest.entries.keys.allSatisfy { cache.markdown(for: $0) != nil }
    let indexURL = baseURL.appendingPathComponent("stories")
    let indexResponse: (Data, HTTPURLResponse)
    do {
      indexResponse = try await get(indexURL, etag: filesPresent ? manifest.indexETag : nil)
    } catch {
      report.outcome = .offline(Self.describe(error))
      return report
    }
    let (data, http) = indexResponse
    if http.statusCode == 304 {
      manifest.lastSync = now
      try? cache.saveManifest(manifest)
      report.lastSync = now
      return report
    }
    guard http.statusCode == 200,
      let index = try? JSONDecoder().decode([StoryIndexEntry].self, from: data)
    else {
      report.outcome = .offline("Bad index response (HTTP \(http.statusCode))")
      return report
    }
    let listed = index.filter { StoryIndexEntry.isValidID($0.id) }

    // 2. Download new and changed stories.
    var allGood = true
    for entry in listed {
      let cached = manifest.entries[entry.id]
      let haveFile = cache.markdown(for: entry.id) != nil
      if let cached, cached.updatedAt == entry.updatedAt, haveFile { continue }
      do {
        let (body, resp) = try await get(
          baseURL.appendingPathComponent("stories").appendingPathComponent(entry.id + ".md"),
          etag: haveFile ? cached?.etag : nil)
        switch resp.statusCode {
        case 304:
          manifest.entries[entry.id] = .init(updatedAt: entry.updatedAt, etag: cached?.etag)
        case 200:
          let text = String(decoding: body, as: UTF8.self)
          // The index id names the cache file; the front matter id is what the app
          // keys stories by. They must agree, or two files could share one id.
          guard let parsed = try? StoryParser.parse(text), parsed.id == entry.id else {
            report.skipped.append(entry.id)
            allGood = false
            continue
          }
          try cache.write(text, for: entry.id)
          manifest.entries[entry.id] = .init(
            updatedAt: entry.updatedAt, etag: resp.value(forHTTPHeaderField: "ETag"))
          report.downloaded.append(entry.id)
        default:
          report.skipped.append(entry.id)
          allGood = false
        }
      } catch {
        report.skipped.append(entry.id)
        allGood = false
      }
    }

    // 3. Prune stories the server no longer lists.
    let listedIDs = Set(listed.map(\.id))
    for id in manifest.entries.keys.sorted() where !listedIDs.contains(id) {
      cache.remove(id)
      manifest.entries[id] = nil
      report.removed.append(id)
    }

    // Keep the index ETag only when everything it lists is cached, so a skipped
    // story is retried on the next sync instead of hiding behind a 304.
    manifest.indexETag = allGood ? http.value(forHTTPHeaderField: "ETag") : nil
    manifest.lastSync = now
    try? cache.saveManifest(manifest)
    report.lastSync = now
    return report
  }

  private func get(_ url: URL, etag: String?) async throws -> (Data, HTTPURLResponse) {
    var request = URLRequest(
      url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
    if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
    let (data, response) = try await session.data(for: request)
    guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
    return (data, http)
  }

  static func describe(_ error: Error) -> String {
    if let e = error as? URLError {
      switch e.code {
      case .notConnectedToInternet, .networkConnectionLost: return "No connection"
      case .timedOut: return "Server did not answer"
      case .cannotFindHost, .cannotConnectToHost: return "Server unreachable"
      case .appTransportSecurityRequiresSecureConnection: return "Insecure URL blocked"
      default: return "Network error \(e.code.rawValue)"
      }
    }
    return error.localizedDescription
  }
}

/// The list shown in the app: synced stories when the cache has any, otherwise the
/// bundled ones. Once the server has delivered stories, it is the source of truth (a
/// bundled story the server dropped is not shown); with an empty cache (first launch,
/// never reached the server) the bundled story keeps the app useful offline.
public enum StoryCatalog {
  public static func merge(cached: [Story], bundled: [Story]) -> [Story] {
    sorted(cached.isEmpty ? bundled : cached)
  }

  /// Newest `date` first, then by id.
  public static func sorted(_ stories: [Story]) -> [Story] {
    stories.sorted {
      switch ($0.date, $1.date) {
      case let (a?, b?) where a != b: return a > b
      case (_?, nil): return true
      case (nil, _?): return false
      default: return $0.id < $1.id
      }
    }
  }
}
