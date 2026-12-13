import Combine
import Foundation

/// The stories list as the app shows it: cached server stories (or the bundled ones when
/// the cache is empty), refreshed in the background from the stories server.
@MainActor
public final class StoryFeed: ObservableObject {
  public enum Status: Equatable {
    case idle
    case syncing
    /// Last sync reached the server. `changes` = stories downloaded or removed.
    case updated(at: Date, changes: Int)
    /// Last sync failed; showing the cache. `lastSync` is the last success, if any.
    case offline(reason: String, lastSync: Date?)
  }

  /// UserDefaults key of the server URL setting (Preferences).
  nonisolated public static let serverURLKey = "FLOStoriesServerURL"
  /// Release: the tower over the tailnet (TLS). Debug: the LAN address, because the
  /// Mac running the simulator is not on the tailnet. Plain http is only ever used when
  /// it is this Debug default or the user typed it (Preferences flags it as unencrypted).
  #if DEBUG
    nonisolated public static let defaultServerURL = "http://192.168.1.10:3567"
  #else
    nonisolated public static let defaultServerURL = "https://tower.taild152e4.ts.net:3568"
  #endif

  /// True for an `http:` server URL: stories travel unencrypted and anyone on the
  /// network path can change them.
  nonisolated public static func isUnencrypted(_ urlString: String) -> Bool {
    StorySyncer.baseURL(from: urlString)?.scheme?.lowercased() == "http"
  }

  public static let shared = StoryFeed()

  @Published public private(set) var stories: [Story]
  @Published public private(set) var status: Status = .idle

  private let cache: StoryCache
  private let bundled: [Story]
  private let session: URLSession
  private let defaults: UserDefaults
  private var task: Task<Void, Never>?

  public init(
    cache: StoryCache = StoryCache(directory: StoryCache.defaultDirectory()),
    bundled: [Story] = StoryLibrary.stories,
    session: URLSession = .shared,
    defaults: UserDefaults = .standard
  ) {
    self.cache = cache
    self.bundled = bundled
    self.session = session
    self.defaults = defaults
    self.stories = StoryCatalog.merge(cached: cache.stories(), bundled: bundled)
  }

  public var serverURLString: String {
    let s = defaults.string(forKey: Self.serverURLKey)?.trimmingCharacters(in: .whitespaces) ?? ""
    return s.isEmpty ? Self.defaultServerURL : s
  }

  public func story(id: String) -> Story? { stories.first { $0.id == id } }

  /// Starts a background sync unless one is running. Returns immediately.
  public func refresh() {
    guard task == nil else { return }
    task = Task { await self.runSync() }
  }

  /// Syncs and waits for the result (pull-to-refresh). Joins a sync already running.
  public func refreshAndWait() async {
    if task == nil { task = Task { await self.runSync() } }
    await task?.value
  }

  private func runSync() async {
    defer { task = nil }
    status = .syncing
    guard let base = StorySyncer.baseURL(from: serverURLString) else {
      status = .offline(reason: "Invalid server URL", lastSync: cache.loadManifest().lastSync)
      return
    }
    let syncer = StorySyncer(baseURL: base, cache: cache, session: session)
    let cache = self.cache
    let bundled = self.bundled
    // Network and disk work off the main actor.
    let (report, merged) = await Task.detached {
      let report = await syncer.sync()
      return (report, StoryCatalog.merge(cached: cache.stories(), bundled: bundled))
    }.value
    if merged != stories { stories = merged }
    switch report.outcome {
    case .synced:
      status = .updated(
        at: report.lastSync ?? Date(), changes: report.downloaded.count + report.removed.count)
    case .offline(let reason):
      status = .offline(reason: reason, lastSync: report.lastSync)
    }
  }
}
