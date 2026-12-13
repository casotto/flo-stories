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
import StoriesKit
import SwiftUI

// Model, built-in story and resolver live in Packages/StoriesKit.

extension Album: StoryResolvableAlbum {}

// MARK: - Views

struct StoriesListView: View {
  /// Synced from the stories server (Preferences > Stories), cached on disk, bundled
  /// story when nothing was ever synced. Refreshes on appear and on pull-to-refresh.
  @ObservedObject private var feed = StoryFeed.shared

  var body: some View {
    List {
      Section {
        ForEach(feed.stories) { story in
          NavigationLink {
            StoryReaderView(story: story)
          } label: {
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
    .refreshable { await feed.refreshAndWait() }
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

  var body: some View {
    ScrollViewReader { proxy in
      content
        .onAppear {
          if albumViewModel.albums.isEmpty { albumViewModel.fetchAlbums() }
          albumViewModel.fetchDownloadedAlbums()
          // Debug: `-FLOStoryScrollTo bitknot` scrolls to that album (or track/heading) block.
          if let target = UserDefaults.standard.string(forKey: "FLOStoryScrollTo"),
            let item = story.identifiedBlocks.first(where: {
              switch $0.block {
              case .album(let ref): return StoryResolver.fold(ref.title) == target
              case .track(let ref): return StoryResolver.fold(ref.title) == target
              case .heading(let s): return StoryResolver.fold(s) == target
              case .paragraph: return false
              }
            })
          {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
              proxy.scrollTo(item.id, anchor: .top)
            }
          }
        }
    }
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
        }
      }
      .padding(.horizontal, 20)
      .padding(.bottom, 120)
    }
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
  @EnvironmentObject var playerViewModel: PlayerViewModel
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
    return StoryResolver.resolve(ref, in: albumViewModel.albums) ?? downloadedAlbum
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
    return StoryResolver.resolve(ref, in: downloaded)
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

          NavigationLink {
            AlbumView(viewModel: albumViewModel)
              .environmentObject(playerViewModel)
              .environmentObject(downloadViewModel)
              .onAppear { albumViewModel.setActiveAlbum(album: album) }
          } label: {
            Label("Open album", systemImage: "chevron.right").font(.subheadline)
          }
        } else {
          Label("Not in your library yet", systemImage: "exclamationmark.circle")
            .font(.subheadline).foregroundColor(.secondary)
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
        let album = StoryResolver.resolve(ref, in: albumViewModel.albums)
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
