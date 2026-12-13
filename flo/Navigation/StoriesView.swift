//
//  StoriesView.swift
//  flo
//
//  Stories: long-form text with embedded album cards that play through flo's
//  own player. v0: one story built into the app; albums are named by artist
//  and title and resolved against the Navidrome library at display time.
//

import NukeUI
import StoriesKit
import SwiftUI

// Model, built-in story and resolver live in Packages/StoriesKit.

extension Album: StoryResolvableAlbum {}

// MARK: - Views

struct StoriesListView: View {
  var body: some View {
    List(StoryLibrary.stories) { story in
      NavigationLink {
        StoryReaderView(story: story)
      } label: {
        VStack(alignment: .leading, spacing: 4) {
          Text(story.title).font(.headline)
          Text(story.dek).font(.subheadline).foregroundColor(.secondary).lineLimit(2)
        }
        .padding(.vertical, 4)
      }
    }
    .navigationTitle("Stories")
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
          // Debug: `-FLOStoryScrollTo bitknot` scrolls to that album block.
          if let target = UserDefaults.standard.string(forKey: "FLOStoryScrollTo"),
            let block = story.blocks.first(where: {
              if case .album(let ref) = $0 { return StoryResolver.fold(ref.title) == target }
              return false
            })
          {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
              proxy.scrollTo(block.id, anchor: .top)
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
        ForEach(story.blocks) { block in
          switch block {
          case .heading(let s):
            Text(s).font(.title2).fontWeight(.bold)
          case .paragraph(let s):
            Text(s).font(.system(.body, design: .serif)).lineSpacing(5)
          case .album(let ref):
            StoryAlbumBlock(ref: ref).id(block.id)
          }
        }
      }
      .padding(.horizontal, 20)
      .padding(.bottom, 120)
    }
    .navigationBarTitleDisplayMode(.inline)
  }
}

struct StoryAlbumBlock: View {
  let ref: StoryAlbumRef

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
      Text(ref.location).font(.caption).foregroundColor(.secondary)

      card

      Text(ref.text).font(.system(.body, design: .serif)).lineSpacing(5)
      if let url = URL(string: ref.bandcampURL) {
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
