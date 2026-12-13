//
//  StoriesView.swift
//  flo
//
//  Stories: long-form text with embedded album cards that play through flo's
//  own player. Stories are Markdown files bundled in StoriesKit (see
//  StoryParser); albums are named by artist and title and resolved against the
//  Navidrome library at display time.
//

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
  @State private var isStarting = false

  private var album: Album? { StoryResolver.resolve(ref, in: albumViewModel.albums) }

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
      #endif
    }
  }

  @ViewBuilder private var card: some View {
    HStack(spacing: 14) {
      cover
      VStack(alignment: .leading, spacing: 8) {
        if let album {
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
    let url = album.map {
      URL(string: albumViewModel.getAlbumCoverArt(id: $0.id, albumCover: $0.albumCover))
    } ?? nil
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
