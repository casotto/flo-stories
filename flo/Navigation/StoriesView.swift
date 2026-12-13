//
//  StoriesView.swift
//  flo
//
//  Stories: long-form text with embedded album cards that play through flo's
//  own player. v0: one story built into the app; albums are named by artist
//  and title and resolved against the Navidrome library at display time.
//

import NukeUI
import SwiftUI

// MARK: - Model

struct Story: Identifiable {
  let id: String
  let title: String
  let dek: String
  let blocks: [StoryBlock]
}

enum StoryBlock: Identifiable {
  case heading(String)
  case paragraph(String)
  case album(StoryAlbumRef)

  var id: String {
    switch self {
    case .heading(let s): return "h:" + s
    case .paragraph(let s): return "p:" + String(s.prefix(40))
    case .album(let ref): return "a:" + ref.artist + "/" + ref.title
    }
  }
}

struct StoryAlbumRef {
  let artist: String
  let title: String
  let location: String
  let bandcampURL: String
  let text: String
}

enum StoryLibrary {
  private static let lorem =
    "Lorem ipsum dolor sit amet, consectetur adipiscing elit. Integer posuere erat a ante "
    + "venenatis dapibus posuere velit aliquet. Vestibulum id ligula porta felis euismod semper. "
    + "Cras mattis consectetur purus sit amet fermentum. Donec ullamcorper nulla non metus auctor "
    + "fringilla, maecenas sed diam eget risus varius blandit sit amet non magna."

  static let stories: [Story] = [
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

// MARK: - Resolution against the library

enum StoryResolver {
  /// Lowercase, strip diacritics and everything that is not a letter or digit.
  static func fold(_ s: String) -> String {
    let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
    return String(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
  }

  static func resolve(_ ref: StoryAlbumRef, in albums: [Album]) -> Album? {
    let title = fold(ref.title)
    let artist = fold(ref.artist)
    let byTitle = albums.filter { fold($0.name) == title }
    return byTitle.first(where: {
      let a = fold($0.albumArtist), b = fold($0.artist)
      return a.contains(artist) || artist.contains(a) || b.contains(artist)
    }) ?? (byTitle.count == 1 ? byTitle.first : nil)
  }
}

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
