//
//  LovedView.swift
//  flo
//
//  "What I loved": a look back at the listening log (StoriesKit `ListeningLog`):
//  albums most repeated, heard through and skipped, and what was played from each
//  story. Aggregation lives in StoriesKit (`ListeningSummary`); this file is the UI.
//
//  DEBUG launch args:
//  - `-FLOLovedSeed YES` shows a synthetic log written to a separate file
//    (`ListeningLog/loved-seed.jsonl`); the real log is never read or written.
//  - `-FLOLovedAutoOpen YES` opens the screen at launch.
//  - `-FLOLovedOpenAlbum YES` then opens the first album of the screen that is in the library.
//

import NukeUI
import StoriesKit
import SwiftUI

// MARK: - Home card

struct LovedHomeCard: View {
  @State private var autoOpen = false

  var body: some View {
    NavigationLink {
      LovedView()
    } label: {
      StatCard(
        title: "What I loved",
        value: "Repeated, finished, skipped",
        icon: "heart.fill",
        color: .pink,
        isWide: true,
        showArrow: true
      )
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("home-loved")
    .navigationDestination(isPresented: $autoOpen) { LovedView() }
    .onAppear {
      #if DEBUG
        if UserDefaults.standard.bool(forKey: "FLOLovedAutoOpen") && !autoOpen {
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { autoOpen = true }
        }
      #endif
    }
  }
}

// MARK: - Screen

struct LovedView: View {
  @EnvironmentObject var albumViewModel: AlbumViewModel
  @EnvironmentObject var playerViewModel: PlayerViewModel
  @EnvironmentObject var downloadViewModel: DownloadViewModel

  @State private var summaries: [ListeningWindow: ListeningSummary] = [:]
  @State private var loaded = false
  @State private var window: ListeningWindow = .all
  @State private var openAlbum: Album?
  @State private var showAlbum = false

  private var summary: ListeningSummary { summaries[window] ?? .empty }
  private var logIsEmpty: Bool { summaries[.all]?.isEmpty ?? true }

  var body: some View {
    Group {
      if !loaded {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if logIsEmpty {
        emptyState(
          title: "Nothing played yet",
          message:
            "Play albums from a story or from your library. What you repeat, hear to the end and skip will show up here.")
      } else {
        content
      }
    }
    .navigationTitle("What I loved")
    .navigationBarTitleDisplayMode(.large)
    .navigationDestination(isPresented: $showAlbum) {
      if let openAlbum {
        AlbumView(viewModel: albumViewModel)
          .environmentObject(playerViewModel)
          .environmentObject(downloadViewModel)
          .onAppear { albumViewModel.setActiveAlbum(album: openAlbum) }
      }
    }
    .onAppear {
      if albumViewModel.albums.isEmpty { albumViewModel.fetchAlbums() }
      load()
    }
    .onChange(of: albumViewModel.albums.count) { _ in debugOpenAlbum() }
  }

  private var content: some View {
    ScrollViewReader { proxy in
    ScrollView {
      // Not lazy: the same album can appear in several sections.
      VStack(alignment: .leading, spacing: 12) {
        Picker("Period", selection: $window) {
          ForEach(ListeningWindow.allCases) { Text($0.label).tag($0) }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("loved-window")

        if summary.isEmpty {
          emptyState(
            title: "Nothing in the last \(window.label)",
            message: "Pick a longer period to see older listening.")
            .padding(.top, 40)
        } else {
          header
          section("Most repeated", icon: "repeat", albums: summary.mostRepeated) { a in
            var s = "Repeated \(a.tally.repeats)×"
            if let top = a.topSong { s += " · “\(top.title)” \(top.tally.plays) plays" }
            return s
          }
          section("Heard to the end", icon: "checkmark.circle", albums: summary.completed) { a in
            "\(a.tally.completes) songs finished · \(Self.duration(a.tally.heard)) heard"
          }
          section("Skipped", icon: "forward.end", albums: summary.skipped) { a in
            "Skipped \(a.tally.skips)× · last \(Self.relative(a.tally.lastPlayed))"
          }
          .id("loved-section-skipped")
          Color.clear.frame(height: 0).id("loved-section-stories")
          ForEach(summary.stories) { story in
            section(
              "From “\(Self.storyTitle(story.id))”", icon: "book.pages", albums: story.albums
            ) { a in Self.counts(a.tally) }
          }
        }
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 120)
    }
    .onAppear {
      #if DEBUG
        // `-FLOLovedScrollTo skipped` (or `stories`) scrolls to that section.
        if let target = UserDefaults.standard.string(forKey: "FLOLovedScrollTo") {
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            proxy.scrollTo("loved-section-\(target)", anchor: .top)
          }
        }
      #endif
    }
    }
  }

  private var header: some View {
    let all = summary.albums.reduce(into: ListeningTally()) { t, a in
      t.starts += a.tally.starts
      t.repeats += a.tally.repeats
      t.heard += a.tally.heard
    }
    var line = "\(all.plays) plays · \(Self.duration(all.heard)) heard · \(summary.albums.count) albums"
    if let top = summary.artists.first, top.tally.score > 0 { line += "\nMost loved artist: \(top.artist)" }
    return Text(line).font(.subheadline).foregroundColor(.secondary)
  }

  @ViewBuilder
  private func section(
    _ title: String, icon: String, albums: [AlbumStats], detail: @escaping (AlbumStats) -> String
  ) -> some View {
    if !albums.isEmpty {
      Label(title, systemImage: icon)
        .font(.title3.weight(.bold))
        .padding(.top, 12)
      ForEach(albums.prefix(10)) { stats in
        LovedAlbumRow(stats: stats, detail: detail(stats))
      }
    }
  }

  private func emptyState(title: String, message: String) -> some View {
    VStack(spacing: 12) {
      Image(systemName: "heart").font(.system(size: 44)).foregroundColor(.pink)
      Text(title).font(.title3.weight(.semibold))
      Text(message).font(.subheadline).foregroundColor(.secondary).multilineTextAlignment(.center)
    }
    .padding(32)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .accessibilityIdentifier("loved-empty")
  }

  // MARK: Loading

  /// Reads the log and builds the three windows off the main thread.
  private func load() {
    let url = Self.logURL()
    let now = Date()
    DispatchQueue.global(qos: .userInitiated).async {
      #if DEBUG
        if UserDefaults.standard.bool(forKey: "FLOLovedSeed") { Self.writeSeed(to: url, now: now) }
      #endif
      let events = ListeningLog(fileURL: url).readAll()
      var built: [ListeningWindow: ListeningSummary] = [:]
      for w in ListeningWindow.allCases { built[w] = ListeningSummary.build(events, window: w, now: now) }
      DispatchQueue.main.async {
        summaries = built
        loaded = true
        debugOpenAlbum()
      }
    }
  }

  private static func logURL() -> URL {
    #if DEBUG
      if UserDefaults.standard.bool(forKey: "FLOLovedSeed") {
        return ListeningLog.defaultFileURL().deletingLastPathComponent()
          .appendingPathComponent("loved-seed.jsonl")
      }
    #endif
    return ListeningLog.defaultFileURL()
  }

  #if DEBUG
    /// Rewrites the separate seed file (never the real log) from the first story's albums.
    private static func writeSeed(to url: URL, now: Date) {
      guard url.lastPathComponent == "loved-seed.jsonl", let story = StoryLibrary.stories.first
      else { return }
      let specs = story.blocks.compactMap { block -> ListeningSeed.AlbumSpec? in
        guard case .album(let ref) = block else { return nil }
        return ListeningSeed.AlbumSpec(artist: ref.artist, album: ref.title, tracks: [])
      }
      try? FileManager.default.removeItem(at: url)
      let log = ListeningLog(fileURL: url)
      log.append(ListeningSeed.events(albums: specs, storyId: story.id, now: now))
      log.flush()
    }
  #endif

  private func debugOpenAlbum() {
    #if DEBUG
      guard UserDefaults.standard.bool(forKey: "FLOLovedOpenAlbum"), loaded, !showAlbum,
        openAlbum == nil
      else { return }
      let candidates = summary.mostRepeated + summary.albums
      if let album = candidates.lazy.compactMap({ resolveAlbum($0, in: albumViewModel.albums) }).first {
        openAlbum = album
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { showAlbum = true }
      }
    #endif
  }

  // MARK: Formatting

  static func storyTitle(_ id: String) -> String {
    (StoryFeed.shared.stories.first { $0.id == id } ?? StoryLibrary.stories.first { $0.id == id })?
      .title ?? id
  }

  static func counts(_ t: ListeningTally) -> String {
    var parts = ["\(t.plays) plays"]
    if t.repeats > 0 { parts.append("\(t.repeats) repeats") }
    if t.completes > 0 { parts.append("\(t.completes) finished") }
    if t.skips > 0 { parts.append("\(t.skips) skipped") }
    return parts.joined(separator: " · ")
  }

  static func duration(_ seconds: Double) -> String {
    let minutes = Int(seconds / 60)
    if minutes < 60 { return "\(minutes) min" }
    return "\(minutes / 60) h \(minutes % 60) min"
  }

  static func relative(_ date: Date?) -> String {
    guard let date else { return "–" }
    let f = RelativeDateTimeFormatter()
    f.unitsStyle = .full
    return f.localizedString(for: date, relativeTo: Date())
  }
}

/// Resolves a log album against the library by artist + title (as the story reader
/// does), falling back to the last album id seen in the log.
func resolveAlbum(_ stats: AlbumStats, in albums: [Album]) -> Album? {
  let ref = StoryAlbumRef(
    artist: stats.artist, title: stats.album, location: "", bandcampURL: "", text: "")
  if !stats.album.isEmpty, let album = StoryResolver.resolve(ref, in: albums) { return album }
  guard let id = stats.lastAlbumId else { return nil }
  return albums.first { $0.id == id }
}

// MARK: - Row

struct LovedAlbumRow: View {
  let stats: AlbumStats
  let detail: String

  @EnvironmentObject var albumViewModel: AlbumViewModel
  @EnvironmentObject var playerViewModel: PlayerViewModel
  @EnvironmentObject var downloadViewModel: DownloadViewModel
  @State private var isStarting = false

  private var album: Album? { resolveAlbum(stats, in: albumViewModel.albums) }

  var body: some View {
    HStack(spacing: 12) {
      if let album {
        NavigationLink {
          AlbumView(viewModel: albumViewModel)
            .environmentObject(playerViewModel)
            .environmentObject(downloadViewModel)
            .onAppear { albumViewModel.setActiveAlbum(album: album) }
        } label: {
          info
        }
        .buttonStyle(.plain)

        Button {
          play(album)
        } label: {
          Image(systemName: isStarting ? "hourglass" : "play.circle.fill")
            .font(.system(size: 30))
            .foregroundColor(.accentColor)
        }
        .buttonStyle(.plain)
        .disabled(isStarting)
        .accessibilityLabel("Play \(stats.album)")
      } else {
        info
      }
    }
    .accessibilityIdentifier("loved-album-\(StoryResolver.fold(stats.album))")
  }

  private var info: some View {
    HStack(spacing: 12) {
      cover
      VStack(alignment: .leading, spacing: 2) {
        Text(stats.album.isEmpty ? "Unknown album" : stats.album)
          .font(.subheadline.weight(.semibold)).lineLimit(1)
        Text(stats.artist).font(.subheadline).foregroundColor(.secondary).lineLimit(1)
        Text(album == nil ? "Not in your library · \(detail)" : detail)
          .font(.caption).foregroundColor(.secondary).lineLimit(2)
      }
      Spacer(minLength: 0)
    }
    .contentShape(Rectangle())
  }

  @ViewBuilder private var cover: some View {
    let url = album.flatMap {
      URL(string: albumViewModel.getAlbumCoverArt(id: $0.id, albumCover: $0.albumCover))
    }
    LazyImage(url: url) { state in
      if let image = state.image {
        image.resizable().aspectRatio(contentMode: .fill)
      } else {
        Color.gray.opacity(0.2).overlay(Image(systemName: "music.note").foregroundColor(.secondary))
      }
    }
    .frame(width: 56, height: 56)
    .clipShape(RoundedRectangle(cornerRadius: 6))
  }

  private func play(_ album: Album) {
    if AlbumService.shared.checkIfAlbumDownloaded(albumID: album.id) {
      var local = album
      local.songs = AlbumService.shared.getSongsByAlbumId(albumId: album.id)
      if !local.songs.isEmpty {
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
        playerViewModel.playItem(item: remote, isFromLocal: false)
      }
    }
  }
}
