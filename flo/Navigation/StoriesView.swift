//
//  StoriesView.swift
//  flo
//
//  Stories: long-form text with embedded album cards that play through flo's
//  own player. Stories are Markdown files bundled in StoriesKit (see
//  StoryParser); albums are named by artist and title and resolved against the
//  Navidrome library at display time.
//

import Combine
import NukeUI
import OSLog
import StoriesKit
import SwiftUI

// Model, built-in story and resolver live in Packages/StoriesKit.

extension Album: StoryResolvableAlbum {}

// MARK: - Views

struct StoriesListView: View {
  /// Synced from the stories server (Preferences > Stories), cached on disk, bundled
  /// story when nothing was ever synced. Refreshes on appear and on pull-to-refresh.
  @ObservedObject private var feed = StoryFeed.shared
  /// Story album cards resolve against `albumViewModel.albums`. The reader fetches it only
  /// when empty (a full fetch is the whole library), so pull-to-refresh is where a
  /// newly downloaded album gets picked up within a session.
  @EnvironmentObject var albumViewModel: AlbumViewModel

  var body: some View {
    List {
      Section {
        ForEach(feed.stories) { story in
          NavigationLink(value: StoryRoute.reader(storyId: story.id)) {
            VStack(alignment: .leading, spacing: 4) {
              Text(story.title).font(.headline)
              Text(story.dek).font(.subheadline).foregroundColor(.secondary).lineLimit(2)
            }
            .padding(.vertical, 4)
          }
          .accessibilityIdentifier("story-row-\(story.id)")
        }
      } header: {
        StoriesSyncStatusLine(status: feed.status)
      }
    }
    .navigationTitle("Stories")
    .refreshable {
      await feed.refreshAndWait()
      await albumViewModel.refreshAlbums()
    }
    .onAppear { feed.refresh() }
  }
}

/// One small line above the list: syncing, updated, or offline (showing the cache).
struct StoriesSyncStatusLine: View {
  let status: StoryFeed.Status

  var body: some View {
    HStack(spacing: 6) {
      switch status {
      case .idle:
        EmptyView()
      case .syncing:
        ProgressView().controlSize(.mini)
        Text("Checking for new stories…")
      case .updated(let at, let changes):
        Image(systemName: "checkmark.circle")
        Text(changes == 0 ? "Up to date · \(Self.time(at))" : "Updated · \(changes) changed · \(Self.time(at))")
      case .offline(let reason, let lastSync):
        Image(systemName: "wifi.slash")
        Text(lastSync.map { "Offline (\(reason)) · saved stories from \(Self.time($0))" }
          ?? "Offline (\(reason)) · showing saved stories")
      }
    }
    .font(.caption)
    .textCase(nil)
    .foregroundColor(.secondary)
    .lineLimit(2)
    // One element (icon + text): VoiceOver reads one line, UI tests read the label.
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("stories-sync-status")
  }

  private static func time(_ date: Date) -> String {
    let f = DateFormatter()
    f.dateStyle = Calendar.current.isDateInToday(date) ? .none : .short
    f.timeStyle = .short
    return f.string(from: date)
  }
}

struct StoryReaderView: View {
  let story: Story
  @EnvironmentObject var albumViewModel: AlbumViewModel
  @EnvironmentObject var libraryRouter: LibraryRouter
  @ObservedObject private var backToStory = BackToStoryController.shared
  /// Restore runs once per reader instance (not again when popping back from an album).
  @State private var didRestore = false
  /// Off until the restore scroll settled, so the first layout (top of the story)
  /// does not overwrite the saved position.
  @State private var tracker = StoryPositionTracker()

  var body: some View {
    ScrollViewReader { proxy in
      content
        .onPreferenceChange(StoryBlockFramesKey.self) { frames in
          tracker.observe(frames: frames, story: story)
        }
        .onAppear {
          backToStory.readerAppeared(storyId: story.id)
          if albumViewModel.albums.isEmpty { albumViewModel.fetchAlbums() }
          albumViewModel.fetchDownloadedAlbums()
          guard !didRestore else { return }
          didRestore = true
          let target = debugScrollTarget() ?? backToStory.positions.target(for: story)
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if let target { proxy.scrollTo(target, anchor: .top) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
              tracker.isTracking = true
              BackToStoryController.log.debug("tracking on, restored \(target ?? "top", privacy: .public)")
            }
          }
          #if DEBUG
            StoryDebugFlow.readerAppeared(
              story: story, albums: albumViewModel, router: libraryRouter)
          #endif
        }
        .onDisappear {
          backToStory.readerDisappeared(storyId: story.id)
          tracker.flush()
        }
    }
  }

  /// Debug: `-FLOStoryScrollTo bitknot` scrolls to that album (or track/heading) block,
  /// in place of the saved position.
  /// Once per launch, so a reader reopened by "Back to story" uses the saved position.
  private static var didDebugScroll = false

  private func debugScrollTarget() -> String? {
    guard !Self.didDebugScroll,
      let target = UserDefaults.standard.string(forKey: "FLOStoryScrollTo")
    else { return nil }
    Self.didDebugScroll = true
    return story.identifiedBlocks.first(where: {
      switch $0.block {
      case .album(let ref): return StoryResolver.fold(ref.title) == target
      case .track(let ref): return StoryResolver.fold(ref.title) == target
      case .heading(let s): return StoryResolver.fold(s) == target
      case .paragraph: return false
      }
    })?.id
  }

  private var content: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        Text(story.title).font(.system(.largeTitle, design: .serif)).fontWeight(.bold)
        Text(story.dek).font(.callout).foregroundColor(.secondary)
        StoryOfflineBar(story: story)
        ForEach(story.identifiedBlocks) { item in
          Group {
            switch item.block {
            case .heading(let s):
              Text(s).font(.title2).fontWeight(.bold)
            case .paragraph(let s):
              StoryInlineText(markdown: s)
            case .album(let ref):
              StoryAlbumBlock(ref: ref, storyId: story.id)
            case .track(let ref):
              StoryTrackRow(ref: ref)
            }
          }
          .id(item.id)
          .background(
            GeometryReader { geo in
              let f = geo.frame(in: .named(StoryBlockFramesKey.space))
              Color.clear.preference(
                key: StoryBlockFramesKey.self,
                value: [StoryBlockFrame(id: item.id, minY: f.minY, maxY: f.maxY)])
            }
          )
        }
      }
      .padding(.horizontal, 20)
      .padding(.bottom, 120)
    }
    .coordinateSpace(name: StoryBlockFramesKey.space)
    // Every link tapped in a story (inline text and the Bandcamp `Link`) goes through
    // this: only https reaches the system; anything else (story:, custom schemes) is
    // dropped in-app, never handed to another app.
    .environment(
      \.openURL,
      OpenURLAction { url in StoryLinkPolicy.systemMayOpen(url) ? .systemAction : .discarded }
    )
    .navigationBarTitleDisplayMode(.inline)
  }
}

/// Paragraph text: inline Markdown (emphasis, https links). `[text](story:id)` links show
/// as plain text until story-to-story navigation exists.
struct StoryInlineText: View {
  let markdown: String

  /// Only https links stay tappable (StoryLinkPolicy); others render as plain text.
  private var attributed: AttributedString { StoryLinkPolicy.attributed(markdown: markdown) }

  var body: some View {
    Text(attributed).font(.system(.body, design: .serif)).lineSpacing(5)
  }
}

/// A single track named in a story. Display only for now.
struct StoryTrackRow: View {
  let ref: StoryTrackRef

  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: "music.note")
        .foregroundColor(.secondary)
        .frame(width: 36, height: 36)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(.secondarySystemBackground)))
      VStack(alignment: .leading, spacing: 2) {
        Text("\(ref.artist) – \(ref.title)").font(.subheadline).fontWeight(.semibold)
        if !ref.album.isEmpty {
          Text(ref.album).font(.caption).italic().foregroundColor(.secondary)
        }
      }
      Spacer(minLength: 0)
    }
    .accessibilityIdentifier("story-track-\(StoryResolver.fold(ref.title))")
  }
}

struct StoryAlbumBlock: View {
  let ref: StoryAlbumRef
  var storyId: String? = nil

  @EnvironmentObject var albumViewModel: AlbumViewModel
  /// Not observed: the player publishes progress every second, and observing it made
  /// every card of the story redraw with it. The card only needs it to start playback.
  private var playerViewModel: PlayerViewModel { .shared }
  @EnvironmentObject var downloadViewModel: DownloadViewModel
  @ObservedObject private var network = NetworkMonitor.shared
  @ObservedObject private var offline = StoryOfflineController.shared
  @State private var isStarting = false
  @State private var debugArtist: Artist?

  private var isOffline: Bool { !network.isOnline || !network.isServerReachable }

  /// Online: the library list (it may come from flo's on-disk cache). Offline: the
  /// downloaded copy first, so play and cover use what is on the device.
  private var album: Album? {
    if isOffline, let local = downloadedAlbum { return local }
    return albumViewModel.storyIndex.resolve(ref) ?? downloadedAlbum
  }

  /// flo's downloaded albums (Core Data), matched by the id saved with the story,
  /// then by artist + title.
  private var downloadedAlbum: Album? {
    let downloaded = albumViewModel.downloadedAlbums
    if let id = offline.manifest.albumID(forKey: StoryBlock.album(ref).id),
      let match = downloaded.first(where: { $0.id == id })
    {
      return match
    }
    return albumViewModel.downloadedStoryIndex.resolve(ref)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Divider()
      Text(ref.artist).font(.title3).fontWeight(.bold)
      Text(ref.title).font(.title3).italic()
      if !ref.location.isEmpty {
        Text(ref.location).font(.caption).foregroundColor(.secondary)
      }

      card

      if !ref.text.isEmpty { StoryInlineText(markdown: ref.text) }
      if let url = StoryLinkPolicy.bandcampURL(ref.bandcampURL) {
        Link("On Bandcamp", destination: url).font(.caption)
      }
    }
    // A container: without it the block's id replaces the ids inside it (story-play, …).
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("story-album-\(StoryResolver.fold(ref.title))")
    .task(id: album?.id) {
      #if DEBUG
        // Debug: `-FLOStoryAutoPlay inferno` plays that album once it resolves.
        if let album, UserDefaults.standard.string(forKey: "FLOStoryAutoPlay")
          == StoryResolver.fold(ref.title)
        {
          play(album)
        }
        // Debug: `-FLOStoryOpenArtist boardsofcanada` opens that album's artist page
        // (the same lookup as the artist link in AlbumView).
        if let album, debugArtist == nil,
          UserDefaults.standard.string(forKey: "FLOStoryOpenArtist") == StoryResolver.fold(ref.artist)
        {
          debugArtist = albumViewModel.artistForNavigation(
            id: album.resolvedArtistId, name: album.albumArtist)
        }
      #endif
    }
    #if DEBUG
      .background(
        NavigationLink(
          isActive: Binding(get: { debugArtist != nil }, set: { if !$0 { debugArtist = nil } })
        ) {
          if let debugArtist {
            ArtistDetailView(artist: debugArtist)
              .environmentObject(albumViewModel)
              .environmentObject(playerViewModel)
              .environmentObject(downloadViewModel)
          }
        } label: {
          EmptyView()
        }
        .hidden()
      )
    #endif
  }

  @ViewBuilder private var card: some View {
    HStack(spacing: 14) {
      cover
      VStack(alignment: .leading, spacing: 8) {
        if let album, isOffline, !AlbumService.shared.checkIfAlbumDownloaded(albumID: album.id) {
          Label("Not saved for offline", systemImage: "wifi.slash")
            .font(.subheadline).foregroundColor(.secondary)
            .accessibilityIdentifier("story-not-saved")
        } else if let album {
          Button {
            play(album)
          } label: {
            Label(isStarting ? "Starting…" : "Play album", systemImage: "play.fill")
              .font(.headline)
              .padding(.horizontal, 14).padding(.vertical, 8)
              .background(Capsule().fill(Color.accentColor))
              .foregroundColor(.white)
          }
          .buttonStyle(.plain)
          .disabled(isStarting)
          .accessibilityIdentifier("story-play")

          // A value on Home's path (not a destination view), so "Back to story" can pop
          // it: setting the path to [list, reader] did nothing while a destination view
          // sat on top of the reader.
          NavigationLink(
            value: LibraryDestination.album(id: album.id, name: album.name, artist: album.artist)
          ) {
            Label("Open album", systemImage: "chevron.right").font(.subheadline)
          }
          .accessibilityIdentifier("story-open-album")
        } else {
          Label("Not in your library yet", systemImage: "exclamationmark.circle")
            .font(.subheadline).foregroundColor(.secondary)
            .accessibilityIdentifier("story-missing")
        }
      }
      Spacer(minLength: 0)
    }
    .padding(12)
    .background(RoundedRectangle(cornerRadius: 14).fill(Color(.secondarySystemBackground)))
  }

  @ViewBuilder private var cover: some View {
    // Passing artist + name lets flo find the cover saved with a download
    // (Media/<artist>/<album>/cover.png) before the cover cache or the server.
    let url: URL? = album.flatMap {
      let path = albumViewModel.getAlbumCoverArt(
        id: $0.id, artistName: $0.artist, albumName: $0.name, albumCover: $0.albumCover)
      return path.hasPrefix("/") ? URL(fileURLWithPath: path) : URL(string: path)
    }
    LazyImage(url: url) { state in
      if let image = state.image {
        image.resizable().aspectRatio(contentMode: .fill)
      } else {
        Color.gray.opacity(0.2).overlay(Image(systemName: "music.note").foregroundColor(.secondary))
      }
    }
    .frame(width: 110, height: 110)
    .clipShape(RoundedRectangle(cornerRadius: 8))
  }

  private func play(_ album: Album) {
    if AlbumService.shared.checkIfAlbumDownloaded(albumID: album.id) {
      var local = album
      local.songs = AlbumService.shared.getSongsByAlbumId(albumId: album.id)
      if !local.songs.isEmpty {
        playerViewModel.setNextPlayContext(storyId: storyId)
        playerViewModel.playItem(item: local, isFromLocal: true)
        return
      }
    }
    isStarting = true
    AlbumService.shared.getSongFromAlbum(id: album.id) { result in
      DispatchQueue.main.async {
        isStarting = false
        guard case .success(let songs) = result, !songs.isEmpty else { return }
        var remote = album
        remote.songs = songs.sorted {
          ($0.discNumber, $0.trackNumber) < ($1.discNumber, $1.trackNumber)
        }
        playerViewModel.setNextPlayContext(storyId: storyId)
        playerViewModel.playItem(item: remote, isFromLocal: false)
      }
    }
  }
}

// MARK: - Offline

/// App glue for "Save for offline": the manifest (StoriesKit) on disk, per-story
/// status from flo's downloads (Core Data `SongEntity` + files), and the save action
/// that goes through flo's own download path.
final class StoryOfflineController: ObservableObject {
  static let shared = StoryOfflineController()

  @Published private(set) var manifest: OfflineManifest
  @Published private(set) var statuses: [String: StoryOfflineStatus] = [:]
  /// Albums of a save whose track list has not come back yet, per story. While a
  /// story is here its Save button is disabled (a double tap would enqueue twice).
  @Published private(set) var pendingSaves: [String: Int] = [:]

  func isSaving(_ story: Story) -> Bool { (pendingSaves[story.id] ?? 0) > 0 }

  private let store = OfflineManifestStore(url: OfflineManifestStore.defaultURL())

  private init() {
    manifest = store.load()
  }

  func status(for story: Story) -> StoryOfflineStatus { statuses[story.id] ?? .notSaved }

  func refreshStatus(for story: Story) {
    var ids = Set<String>()
    for album in manifest.entry(for: story.id)?.albums ?? [] {
      ids.formUnion(Self.downloadedTrackIDs(albumID: album.albumID))
    }
    let status = StoryOfflineStatus.compute(
      entry: manifest.entry(for: story.id), downloadedTrackIDs: ids)
    if statuses[story.id] != status { statuses[story.id] = status }
  }

  /// Track ids of an album whose file is on the device.
  static func downloadedTrackIDs(albumID: String) -> Set<String> {
    let songs = CoreDataManager.shared.getRecordByKey(
      entity: SongEntity.self, key: \SongEntity.albumId, value: albumID)
    return Set(
      songs.compactMap { song -> String? in
        guard let path = song.fileURL, !path.isEmpty,
          LocalFileManager.shared.fileExists(fileName: path)
        else { return nil }
        return song.mediaFileId ?? song.id
      })
  }

  /// For each album: fetch its tracks, record it in the manifest, save cover and
  /// metadata (`AlbumViewModel.downloadAlbum`), then enqueue the tracks that are not
  /// on the device yet (`DownloadViewModel.addItem`).
  func save(
    story: Story, albums: [(key: String, album: Album)], albumViewModel: AlbumViewModel,
    downloadViewModel: DownloadViewModel
  ) {
    guard !isSaving(story), !albums.isEmpty else { return }
    pendingSaves[story.id] = albums.count
    for (key, album) in albums {
      AlbumService.shared.getSongFromAlbum(id: album.id) { [weak self] result in
        DispatchQueue.main.async {
          guard let self else { return }
          let left = (self.pendingSaves[story.id] ?? 1) - 1
          self.pendingSaves[story.id] = left > 0 ? left : nil
          guard case .success(let songs) = result, !songs.isEmpty else { return }
          var full = album
          full.songs = songs.sorted {
            ($0.discNumber, $0.trackNumber) < ($1.discNumber, $1.trackNumber)
          }
          self.manifest.record(
            OfflineAlbumEntry(albumKey: key, albumID: album.id, trackIDs: full.songs.map(\.id)),
            storyID: story.id)
          try? self.store.save(self.manifest)
          self.cacheArtist(of: album, storyID: story.id)

          let hasAlbumRecord = !CoreDataManager.shared.getRecordByKey(
            entity: PlaylistEntity.self, key: \PlaylistEntity.id, value: album.id, limit: 1
          ).isEmpty
          if !hasAlbumRecord { albumViewModel.downloadAlbum(full) }

          let onDevice = Self.downloadedTrackIDs(albumID: album.id)
          var missing = full
          // Leave out tracks already waiting or downloading in flo's queue.
          let inQueue = Set(
            downloadViewModel.downloadItems.filter {
              $0.status == .idle || $0.status == .queued || $0.status == .downloading
            }.map(\.song.id))
          missing.songs = full.songs.filter { !onDevice.contains($0.id) && !inQueue.contains($0.id) }
          if !missing.songs.isEmpty { downloadViewModel.addItem(missing) }
          self.refreshStatus(for: story)
        }
      }
    }
  }
}

extension StoryOfflineController {
  /// S6: records the album's artist with the story and caches its info and album
  /// list (`StoryArtistOffline`), so the artist page works offline.
  func cacheArtist(of album: Album, storyID: String) {
    let id = album.resolvedArtistId
    guard !id.isEmpty else { return }
    let name = album.albumArtist.isEmpty ? album.artist : album.albumArtist
    manifest.recordArtist(OfflineArtistEntry(artistID: id, name: name), storyID: storyID)
    try? store.save(manifest)
    StoryArtistOffline.shared.refresh(artistID: id, name: name)
  }

  /// Stories saved before S6 have albums but no artists, and a cache fetch may have
  /// failed: cache the missing artists of the saved albums, when online.
  func backfillArtists(story: Story, albums: [(key: String, album: Album)]) {
    guard let entry = manifest.entry(for: story.id) else { return }
    let savedKeys = Set(entry.albums.map(\.albumKey))
    var known = Set(
      entry.artists.map(\.artistID).filter {
        StoryArtistOffline.shared.cachedRecord(artistID: $0) != nil
      })
    for (key, album) in albums where savedKeys.contains(key) {
      let id = album.resolvedArtistId
      guard !id.isEmpty, known.insert(id).inserted else { continue }
      cacheArtist(of: album, storyID: story.id)
    }
  }
}

/// "Save for offline" under the story's dek, then a progress ring
/// (downloaded tracks / all tracks of the story's saved albums) and a done state.
struct StoryOfflineBar: View {
  let story: Story

  @EnvironmentObject var albumViewModel: AlbumViewModel
  @EnvironmentObject var downloadViewModel: DownloadViewModel
  @ObservedObject private var network = NetworkMonitor.shared
  @ObservedObject private var offline = StoryOfflineController.shared
  @State private var didAutoSave = false

  private var status: StoryOfflineStatus { offline.status(for: story) }
  private var isOffline: Bool { !network.isOnline || !network.isServerReachable }

  /// The story's albums that resolve in the library, keyed by block id.
  private var resolvedAlbums: [(key: String, album: Album)] {
    var seen = Set<String>()
    var result: [(key: String, album: Album)] = []
    for block in story.blocks {
      guard case .album(let ref) = block, seen.insert(block.id).inserted,
        let album = albumViewModel.storyIndex.resolve(ref)
      else { continue }
      #if DEBUG
        // Debug: `-FLOStorySaveOnly inferno` saves only that album (keeps sim runs small).
        if let only = UserDefaults.standard.string(forKey: "FLOStorySaveOnly"),
          StoryResolver.fold(ref.title) != only
        {
          continue
        }
      #endif
      result.append((block.id, album))
    }
    return result
  }

  private var isQueueIdle: Bool {
    !downloadViewModel.downloadItems.contains {
      $0.status == .downloading || $0.status == .queued || $0.status == .idle
    }
  }

  var body: some View {
    HStack(spacing: 12) {
      ring
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.subheadline).fontWeight(.semibold)
        Text(subtitle).font(.caption).foregroundColor(.secondary)
      }
      Spacer(minLength: 0)
      if showsButton {
        Button(status.state == .notSaved ? "Save" : "Resume", action: save)
          .font(.subheadline.weight(.semibold))
          .padding(.horizontal, 14).padding(.vertical, 6)
          .background(Capsule().fill(Color.accentColor.opacity(canSave ? 1 : 0.3)))
          .foregroundColor(.white)
          .buttonStyle(.plain)
          .disabled(!canSave)
          .accessibilityIdentifier("story-save-offline")
      }
    }
    .padding(12)
    .background(RoundedRectangle(cornerRadius: 14).fill(Color(.secondarySystemBackground)))
    .accessibilityIdentifier("story-offline-bar")
    .onAppear { offline.refreshStatus(for: story) }
    .onReceive(
      downloadViewModel.$downloadItems.throttle(
        for: .seconds(1), scheduler: RunLoop.main, latest: true)
    ) { _ in
      let before = status.state
      offline.refreshStatus(for: story)
      if before != status.state || status.state == .saving {
        albumViewModel.fetchDownloadedAlbums()
      }
    }
    .task(id: albumViewModel.albums.count) {
      if !isOffline {
        offline.backfillArtists(story: story, albums: resolvedAlbums)
      }
      #if DEBUG
        // Debug: `-FLOStoryAutoSave YES` taps "Save" once the library has loaded.
        if UserDefaults.standard.bool(forKey: "FLOStoryAutoSave"), !didAutoSave,
          !resolvedAlbums.isEmpty, status.state != .saved
        {
          didAutoSave = true
          save()
        }
      #endif
    }
  }

  private var canSave: Bool { !isOffline && !resolvedAlbums.isEmpty && !offline.isSaving(story) }

  /// "Save" when nothing is saved; "Resume" when saving stalled (failed or
  /// interrupted downloads); nothing while downloads run or when done.
  private var showsButton: Bool {
    switch status.state {
    case .notSaved: return true
    case .saving: return isQueueIdle
    case .saved: return false
    }
  }

  private var title: String {
    switch status.state {
    case .notSaved: return "Save for offline"
    case .saving: return "Saving for offline…"
    case .saved: return "Saved for offline"
    }
  }

  private var subtitle: String {
    switch status.state {
    case .notSaved:
      if isOffline { return "Connect to save this story's albums" }
      let n = resolvedAlbums.count
      return n == 0 ? "No albums from your library yet" : "\(n) album\(n == 1 ? "" : "s") from your library"
    case .saving:
      return "\(status.downloadedTracks) of \(status.totalTracks) tracks · \(status.downloadedAlbums) of \(status.totalAlbums) albums"
    case .saved:
      return "\(status.totalAlbums) album\(status.totalAlbums == 1 ? "" : "s") · \(status.totalTracks) tracks on this device"
    }
  }

  @ViewBuilder private var ring: some View {
    ZStack {
      Circle().stroke(Color.secondary.opacity(0.25), lineWidth: 4)
      Circle()
        .trim(from: 0, to: status.state == .saved ? 1 : status.fraction)
        .stroke(
          status.state == .saved ? Color.green : Color.accentColor,
          style: StrokeStyle(lineWidth: 4, lineCap: .round)
        )
        .rotationEffect(.degrees(-90))
        .animation(.easeInOut(duration: 0.3), value: status.fraction)
      Image(systemName: icon)
        .font(.system(size: 14, weight: .bold))
        .foregroundColor(status.state == .saved ? .green : .accentColor)
    }
    .frame(width: 36, height: 36)
    .accessibilityIdentifier("story-offline-ring")
  }

  private var icon: String {
    switch status.state {
    case .notSaved: return isOffline ? "wifi.slash" : "arrow.down"
    case .saving: return "arrow.down"
    case .saved: return "checkmark"
    }
  }

  private func save() {
    StoryOfflineController.shared.save(
      story: story, albums: resolvedAlbums, albumViewModel: albumViewModel,
      downloadViewModel: downloadViewModel)
  }
}

// MARK: - Back to story (S3)

/// Values pushed on Home's `NavigationStack(path: $libraryRouter.homePath)` for stories,
/// so the "Back to story" pill can rebuild the stack (list, then reader) from anywhere.
enum StoryRoute: Hashable {
  case list
  case reader(storyId: String)
}

struct StoryRouteView: View {
  let route: StoryRoute
  @ObservedObject private var feed = StoryFeed.shared

  var body: some View {
    switch route {
    case .list:
      StoriesListView()
    case .reader(let id):
      if let story = feed.story(id: id) {
        StoryReaderView(story: story)
      } else {
        Text("Story unavailable").foregroundColor(.secondary)
      }
    }
  }
}

struct StoryBlockFrame: Equatable {
  let id: String
  let minY: CGFloat
  let maxY: CGFloat
}

/// Frames of the reader's blocks in the scroll view's coordinate space, in story order.
struct StoryBlockFramesKey: PreferenceKey {
  static let space = "story-reader-scroll"
  static var defaultValue: [StoryBlockFrame] = []
  static func reduce(value: inout [StoryBlockFrame], nextValue: () -> [StoryBlockFrame]) {
    value.append(contentsOf: nextValue())
  }
}

/// Follows the top-most visible block while the reader scrolls and records it in
/// `BackToStoryController.positions`; the file is written at most once a second.
@MainActor final class StoryPositionTracker {
  /// Turning tracking on records the block currently at the top.
  var isTracking = false {
    didSet {
      if isTracking, let lastFrames, let lastStory { observe(frames: lastFrames, story: lastStory) }
    }
  }
  private var lastFrames: [StoryBlockFrame]?
  private var lastStory: Story?
  private var lastBlockID: String?
  private var loggedFrames = false

  func observe(frames: [StoryBlockFrame], story: Story) {
    lastFrames = frames
    lastStory = story
    #if DEBUG
      if !loggedFrames {
        loggedFrames = true
        BackToStoryController.log.debug("frames \(frames.count) tracking=\(self.isTracking)")
      }
    #endif
    guard isTracking,
      let id = ReadingPosition.topVisibleBlock(
        frames: frames.map { (id: $0.id, minY: Double($0.minY), maxY: Double($0.maxY)) }),
      id != lastBlockID,
      let position = ReadingPosition(blockID: id, in: story)
    else { return }
    lastBlockID = id
    BackToStoryController.shared.record(position, storyId: story.id)
  }

  func flush() { BackToStoryController.shared.saveNow() }
}

/// Reading positions, which story readers are on screen, and the story the playing
/// song comes from. Drives the "Back to story" pill above the mini player.
@MainActor final class BackToStoryController: ObservableObject {
  static let shared = BackToStoryController()

  let positions = ReadingPositionStore(url: ReadingPositionStore.defaultURL())
  /// Story of the playing song (`PlayerViewModel.playingStoryId`), nil when the song
  /// does not come from a story.
  @Published private(set) var playingStoryId: String?
  /// Stories whose reader is on screen. Last event wins: SwiftUI can call `onAppear`
  /// twice for one push (seen in the simulator) but `onDisappear` once.
  @Published private(set) var visibleStories: Set<String> = []
  static let log = Logger(subsystem: "dev.miniapps.flostories", category: "BackToStory")

  private var cancellables = Set<AnyCancellable>()
  private var saveScheduled = false
  /// `read` records for the listening log: one per story per 30 s, plus on leaving.
  private let readThrottle = ReadLogThrottle()

  private init() {
    let player = PlayerViewModel.shared
    let positions = self.positions
    PlayerViewModel.storyBlockProvider = { positions.position(forStory: $0)?.blockID }
    // `@Published` fires before the value is stored: read after the main-queue hop.
    Publishers.CombineLatest3(player.$queue, player.$activeQueueIdx, player.$shouldHidePlayer)
      .map { _ in () }
      .merge(with: NotificationCenter.default
        .publisher(for: UIApplication.willEnterForegroundNotification).map { _ in () })
      .receive(on: DispatchQueue.main)
      .sink { [weak self] in self?.refreshPlaying() }
      .store(in: &cancellables)
  }

  func refreshPlaying() {
    let player = PlayerViewModel.shared
    let id = player.hasNowPlaying() && !player.shouldHidePlayer ? player.playingStoryId : nil
    if id != playingStoryId {
      Self.log.debug("playing story \(id ?? "-", privacy: .public)")
      playingStoryId = id
    }
  }

  /// The pill shows for a story that is playing, known to the feed, and not on screen.
  var pillStoryId: String? {
    guard let id = playingStoryId, !visibleStories.contains(id),
      StoryFeed.shared.story(id: id) != nil
    else { return nil }
    return id
  }

  func readerAppeared(storyId: String) {
    Self.log.debug("reader appeared \(storyId, privacy: .public)")
    visibleStories.insert(storyId)
    refreshPlaying()
  }

  func readerDisappeared(storyId: String) {
    Self.log.debug("reader disappeared \(storyId, privacy: .public)")
    visibleStories.remove(storyId)
    if let read = readThrottle.leave(storyId: storyId, at: Date()) { logRead(read) }
  }

  func record(_ position: ReadingPosition, storyId: String) {
    let saved = StoryOfflineController.shared.statuses[storyId]?.state == .saved
    if let read = readThrottle.note(storyId: storyId, block: position.blockID, saved: saved, at: Date()) {
      logRead(read)
    }
    guard positions.set(position, forStory: storyId) else { return }
    Self.log.debug(
      "position \(storyId, privacy: .public) -> \(position.blockID, privacy: .public) (album \(position.albumBlockID ?? "-", privacy: .public))"
    )
    guard !saveScheduled else { return }
    saveScheduled = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.saveNow() }
  }

  func saveNow() {
    saveScheduled = false
    try? positions.save()
  }

  private func logRead(_ read: ReadRecord) {
    PlayerViewModel.shared.listeningLog.append(.read(read))
    Self.log.debug(
      "read \(read.storyId, privacy: .public) \(read.block, privacy: .public) saved=\(read.saved)")
  }

  /// Home tab, stack rebuilt as Stories list → reader; the reader restores the saved block.
  func open(storyId: String, router: LibraryRouter) {
    Self.log.debug("open \(storyId, privacy: .public)")
    saveNow()
    router.selectedTab = .home
    var path = NavigationPath()
    path.append(StoryRoute.list)
    path.append(StoryRoute.reader(storyId: storyId))
    router.homePath = path
  }
}

/// "Back to story" capsule shown just above the mini player.
struct BackToStoryPill: View {
  let router: LibraryRouter
  @ObservedObject private var controller = BackToStoryController.shared
  @ObservedObject private var feed = StoryFeed.shared

  var body: some View {
    if let id = controller.pillStoryId, let story = feed.story(id: id) {
      Button {
        controller.open(storyId: id, router: router)
      } label: {
        HStack(spacing: 6) {
          Image(systemName: "book.pages")
          Text("Back to story").fontWeight(.semibold)
          Text("· \(story.title)").foregroundColor(.white.opacity(0.85)).lineLimit(1)
        }
        .font(.subheadline)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Capsule().fill(Color.accentColor))
        .foregroundColor(.white)
        .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
      }
      .buttonStyle(.plain)
      .padding(.horizontal, 24)
      .transition(.move(edge: .bottom).combined(with: .opacity))
      .accessibilityIdentifier("back-to-story")
      #if DEBUG
        .task(id: id) { await StoryDebugFlow.pillShown(storyId: id, router: router) }
      #endif
    }
  }
}

#if DEBUG
  /// Drives the S3 flow without taps. Seconds count from the first reader appearance:
  /// `-FLOStoryOpenAlbumAfter N` opens the album named by `-FLOStoryAutoPlay` (or
  /// `-FLOStoryScrollTo`), `-FLOOpenArtistAfter N` its artist,
  /// `-FLOSelectTabAfter N` switches to the Library tab, and
  /// `-FLOTapBackToStoryAfter N` taps the pill N seconds after it first shows.
  @MainActor enum StoryDebugFlow {
    private static var didStart = false
    private static var didTapPill = false

    static func readerAppeared(story: Story, albums: AlbumViewModel, router: LibraryRouter) {
      guard !didStart else { return }
      didStart = true
      let d = UserDefaults.standard
      let title = d.string(forKey: "FLOStoryAutoPlay") ?? d.string(forKey: "FLOStoryScrollTo")
      let ref: StoryAlbumRef? = story.blocks.lazy.compactMap { block -> StoryAlbumRef? in
        if case .album(let r) = block, StoryResolver.fold(r.title) == title { return r }
        return nil
      }.first
      func after(_ key: String, _ action: @escaping () -> Void) {
        let s = d.double(forKey: key)
        guard s > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: action)
      }
      after("FLOStoryOpenAlbumAfter") {
        guard let ref, let album = StoryResolver.resolve(ref, in: albums.albums) else {
          BackToStoryController.log.debug("debug: album not resolved")
          return
        }
        BackToStoryController.log.debug("debug: open album \(album.name, privacy: .public)")
        router.homePath.append(
          LibraryDestination.album(id: album.id, name: album.name, artist: album.artist))
      }
      after("FLOOpenArtistAfter") {
        guard let ref, let album = StoryResolver.resolve(ref, in: albums.albums) else { return }
        router.homePath.append(
          LibraryDestination.artist(id: album.resolvedArtistId, name: album.artist))
      }
      after("FLOSelectTabAfter") { router.selectedTab = .library }
    }

    static func pillShown(storyId: String, router: LibraryRouter) async {
      let s = UserDefaults.standard.double(forKey: "FLOTapBackToStoryAfter")
      guard s > 0, !didTapPill else { return }
      try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000))
      guard !didTapPill, BackToStoryController.shared.pillStoryId == storyId else { return }
      didTapPill = true
      BackToStoryController.shared.open(storyId: storyId, router: router)
    }
  }
#endif
