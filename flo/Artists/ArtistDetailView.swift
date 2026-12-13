//
//  ArtistDetailView.swift
//  flo
//
//  Created by rizaldy on 17/11/24.
//

import StoriesKit
import SwiftUI

struct ArtistDetailView: View {
  @EnvironmentObject var viewModel: AlbumViewModel
  @EnvironmentObject var playerViewModel: PlayerViewModel
  @EnvironmentObject var downloadViewModel: DownloadViewModel
  @EnvironmentObject var pins: PinnedStore

  @StateObject var artistDetailViewModel = ArtistDetailViewModel()

  @State private var isExpanded = false
  @State private var displayAlert: Bool = false

  // Flo Stories (S6): artist page offline, from the cache filled when a story is saved.
  @ObservedObject private var network = NetworkMonitor.shared
  @State private var offlineRecord: StoryArtistOffline.Record?
  @State private var debugOpenAlbum: Album?

  let artist: Artist

  private var isOffline: Bool { !network.isOnline || !network.isServerReachable }

  /// Every album of the cached list, downloaded ones marked (and standing in for
  /// their cached entry), plus downloaded albums of this artist the cache misses.
  private var offlineRows: [OfflineArtistAlbum<Album>] {
    OfflineArtistAlbums.merge(
      cached: offlineRecord?.albums ?? [], downloaded: viewModel.downloadedAlbums,
      artistName: offlineRecord?.name ?? artist.name,
      id: \.id, title: \.name, artistNames: { [$0.albumArtist, $0.artist] })
  }

  /// A placeholder artist (opened from a downloaded album) has no biography; the
  /// cached one does.
  private var displayedArtist: Artist {
    if artist.biography == nil, let cached = offlineRecord?.artist { return cached }
    return artist
  }

  @Environment(\.horizontalSizeClass) private var horizontalSizeClass

  private var columns: [GridItem] {
    if horizontalSizeClass == .regular {
      return Array(repeating: GridItem(.flexible()), count: 4)
    } else {
      return Array(repeating: GridItem(.flexible()), count: 2)
    }
  }

  func stripBiography(biography: String) -> String {
    guard let regex = try? NSRegularExpression(pattern: "<a[^>]*>.*?</a>") else {
      return biography.isEmpty ? "No biography available" : biography
    }

    let range = NSRange(location: 0, length: biography.utf16.count)

    let stripped = regex.stringByReplacingMatches(
      in: biography, range: range, withTemplate: ""
    )

    return stripped == "" ? "No biography available" : stripped
  }

  private func playArtistTracks(shuffle: Bool) {
    if isOffline {
      // Offline: the downloaded albums of this artist, from local files.
      let songs = offlineRows.filter(\.isDownloaded).flatMap {
        AlbumService.shared.getSongsByAlbumId(albumId: $0.album.id).sorted {
          ($0.discNumber, $0.trackNumber) < ($1.discNumber, $1.trackNumber)
        }
      }
      guard !songs.isEmpty else {
        artistDetailViewModel.errorMessage = "No downloaded songs for this artist."
        displayAlert = true
        return
      }
      let collection = SongCollection(id: artist.id, name: artist.name, songs: songs)
      if shuffle {
        playerViewModel.shuffleItem(item: collection, isFromLocal: true)
      } else {
        playerViewModel.playItem(item: collection, isFromLocal: true)
      }
      return
    }
    artistDetailViewModel.fetchArtistSongs(albums: viewModel.artistAlbums) { songs in
      if songs.isEmpty {
        artistDetailViewModel.errorMessage = "No songs found for this artist."
        displayAlert = true
      } else {
        let collection = SongCollection(id: artist.id, name: artist.name, songs: songs)
        if shuffle {
          playerViewModel.shuffleItem(item: collection, isFromLocal: false)
        } else {
          playerViewModel.playItem(item: collection, isFromLocal: false)
        }
      }
    }
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading) {
        HStack(alignment: .top, spacing: 16) {
          if isOffline {
            offlineArtistImage
          } else {
            ArtistImageView(artist: artist, size: 88)
          }

          VStack(alignment: .leading, spacing: 6) {
            Text(artist.name)
              .customFont(.title)
              .fontWeight(.bold)
              .multilineTextAlignment(.leading)
              .frame(maxWidth: .infinity, alignment: .leading)

            Text(stripBiography(biography: displayedArtist.biography ?? ""))
              .customFont(.subheadline)
              .lineSpacing(3)
              .multilineTextAlignment(.leading)
              .lineLimit(isExpanded ? nil : 3)
              .onTapGesture {
                isExpanded.toggle()
              }
          }
        }
      }
      .padding()
      .onAppear {
        viewModel.fetchAlbumsByArtist(id: artist.id)
        viewModel.fetchDownloadedAlbums()
        offlineRecord = StoryArtistOffline.shared.record(for: artist)
        if !isOffline { StoryArtistOffline.shared.refreshIfSaved(artist: artist) }
      }
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 12) {
          Button(action: {
            playArtistTracks(shuffle: false)
          }) {
            if artistDetailViewModel.isLoadingTracks {
              ProgressView()
                .tint(Color(UIColor.systemBackground))
            } else {
              Image(systemName: "play.fill")
            }
          }
          .font(.headline)
          .frame(width: 44, height: 44)
          .background(Color.accentColor)
          .foregroundStyle(.background)
          .clipShape(Circle())
          .accessibilityLabel("Play artist tracks")
          .disabled(
            artistDetailViewModel.isLoadingTracks
              || artistDetailViewModel.isLoadingRadio || artistDetailViewModel.isLoadingTopSongs
          )

          Button(action: {
            playArtistTracks(shuffle: true)
          }) {
            if artistDetailViewModel.isLoadingTracks {
              ProgressView()
            } else {
              Image(systemName: "shuffle")
            }
          }
          .font(.headline)
          .frame(width: 44, height: 44)
          .background(Color.accentColor.opacity(0.15))
          .foregroundStyle(Color.accentColor)
          .clipShape(Circle())
          .accessibilityLabel("Shuffle artist tracks")
          .disabled(
            artistDetailViewModel.isLoadingTracks
              || artistDetailViewModel.isLoadingRadio || artistDetailViewModel.isLoadingTopSongs
          )

          Button(action: {
            artistDetailViewModel.fetchArtistRadio(artist: artist)
          }) {
            HStack(spacing: 6) {
              Group {
                if artistDetailViewModel.isLoadingRadio {
                  ProgressView()
                    .tint(Color(UIColor.systemBackground))
                } else {
                  Image(systemName: "dot.radiowaves.left.and.right")
                }
              }
              // Fixed slot so the spinner swaps the icon 1:1 — text stays
              // put and the button never changes width while loading.
              .frame(width: 20, height: 20)
              Text("Play Artist Radio")
            }
            .font(.subheadline)
            .fontWeight(.semibold)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.accentColor)
            .cornerRadius(16)
            .fixedSize(horizontal: true, vertical: false)
          }
          .foregroundStyle(.background)
          .disabled(
            artistDetailViewModel.isLoadingRadio || artistDetailViewModel.isLoadingTopSongs
              || artistDetailViewModel.isLoadingTracks || isOffline
          )
          .opacity(isOffline ? 0.35 : 1)

          Button(action: {
            artistDetailViewModel.fetchTopSongs(artist: artist)
          }) {
            HStack(spacing: 6) {
              Group {
                if artistDetailViewModel.isLoadingTopSongs {
                  ProgressView()
                    .tint(Color(UIColor.systemBackground))
                } else {
                  Image(systemName: "star")
                }
              }
              // Fixed slot so the spinner swaps the icon 1:1 — text stays
              // put and the button never changes width while loading.
              .frame(width: 20, height: 20)
              Text("Play Top Songs")
            }
            .font(.subheadline)
            .fontWeight(.semibold)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.accentColor)
            .cornerRadius(16)
            .fixedSize(horizontal: true, vertical: false)
          }
          .foregroundStyle(.background)
          .disabled(
            artistDetailViewModel.isLoadingRadio || artistDetailViewModel.isLoadingTopSongs
              || artistDetailViewModel.isLoadingTracks || isOffline
          )
          .opacity(isOffline ? 0.35 : 1)
        }
        .padding(.horizontal)
      }
      .padding(.bottom, 8)

      LazyVGrid(columns: columns) {
        if isOffline {
          offlineGrid
        } else {
        ForEach(viewModel.artistAlbums) { album in
          NavigationLink {
            AlbumView(viewModel: viewModel)
              .environmentObject(playerViewModel)
              .environmentObject(downloadViewModel)
              .onAppear {
                viewModel.setActiveAlbum(album: album)
              }
          } label: {
            AlbumsView(viewModel: viewModel, album: album)
          }
        }
        }
      }.padding(.bottom, playerContentBottomPadding(viewModel: playerViewModel, iPhoneActive: 100, iPhoneInactive: 12))
    }
    #if DEBUG
      .background(debugAlbumLink)
      .task(id: offlineRows.filter(\.isDownloaded).count) { debugOpenAlbumIfAsked() }
    #endif
    .onReceive(artistDetailViewModel.playableSongs) { songs in
      if songs.isEmpty {
        displayAlert = true
      } else {
        let playable = RadioEntity(
          id: artist.id,
          name: "\(artist.name) Radio",
          songs: songs,
          artist: artist.name
        )
        playerViewModel.playItem(item: playable, isFromLocal: false)
      }
    }
    .alert("Artist", isPresented: $displayAlert) {
      Button("OK") {
        artistDetailViewModel.errorMessage = nil
      }
    } message: {
      Text(artistDetailViewModel.errorMessage ?? "")
    }
    .toolbar {
      Button(action: {
        pins.toggle(artist: artist)
      }) {
        Label(
          pins.isPinned(artist: artist) ? "Unpin artist" : "Pin artist",
          systemImage: pins.isPinned(artist: artist) ? "pin.fill" : "pin"
        )
      }
    }
  }

  // MARK: - Offline (Flo Stories S6)

  @ViewBuilder private var offlineGrid: some View {
    ForEach(offlineRows, id: \.album.id) { row in
      if row.isDownloaded {
        NavigationLink {
          AlbumView(viewModel: viewModel)
            .environmentObject(playerViewModel)
            .environmentObject(downloadViewModel)
            .onAppear { viewModel.setActiveAlbum(album: row.album) }
        } label: {
          AlbumsView(viewModel: viewModel, album: row.album, isDownloadScreen: true)
            .overlay(alignment: .topLeading) {
              Label("Downloaded", systemImage: "arrow.down.circle.fill")
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Capsule().fill(Color.green))
                .foregroundColor(.white)
                .padding(22)
            }
        }
        .accessibilityIdentifier("artist-offline-album-\(StoryResolver.fold(row.album.name))")
      } else {
        AlbumsView(viewModel: viewModel, album: row.album)
          .saturation(0)
          .opacity(0.4)
          .overlay {
            Label("Not saved for offline", systemImage: "wifi.slash")
              .font(.caption2.weight(.semibold))
              .padding(.horizontal, 8).padding(.vertical, 4)
              .background(Capsule().fill(Color(.systemBackground).opacity(0.9)))
              .foregroundColor(.secondary)
              .padding(.bottom, 40)
          }
          .allowsHitTesting(false)
          .accessibilityElement(children: .combine)
          .accessibilityAddTraits(.isStaticText)
          .accessibilityHint("Not saved for offline")
      }
    }
  }

  #if DEBUG
    /// Debug: `-FLOArtistOpenAlbum inferno` opens that downloaded album from this page
    /// when offline and, with `-FLOArtistAutoPlay YES`, plays it the way AlbumView's
    /// Play button does.
    private func debugOpenAlbumIfAsked() {
      guard isOffline, debugOpenAlbum == nil,
        let target = UserDefaults.standard.string(forKey: "FLOArtistOpenAlbum"),
        let row = offlineRows.first(where: {
          $0.isDownloaded && StoryResolver.fold($0.album.name) == target
        })
      else { return }
      debugOpenAlbum = row.album
    }

    private var debugAlbumLink: some View {
      NavigationLink(
        isActive: Binding(
          get: { debugOpenAlbum != nil }, set: { if !$0 { debugOpenAlbum = nil } })
      ) {
        AlbumView(viewModel: viewModel)
          .environmentObject(playerViewModel)
          .environmentObject(downloadViewModel)
          .onAppear {
            guard let album = debugOpenAlbum else { return }
            viewModel.setActiveAlbum(album: album)
            if UserDefaults.standard.bool(forKey: "FLOArtistAutoPlay") {
              DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                playerViewModel.playItem(item: viewModel.album, isFromLocal: viewModel.isDownloaded)
              }
            }
          }
      } label: {
        EmptyView()
      }
      .hidden()
    }
  #endif

  /// Offline the artist image cannot load: show the cover of a downloaded album of
  /// this artist (on the device), else flo's placeholder.
  @ViewBuilder private var offlineArtistImage: some View {
    let cover: UIImage? = offlineRows.lazy.filter(\.isDownloaded).compactMap { row -> UIImage? in
      let album = row.album
      return UIImage(
        contentsOfFile: viewModel.getAlbumCoverArt(
          id: album.id, artistName: album.artist, albumName: album.name,
          albumCover: album.albumCover))
    }.first
    Group {
      if let cover {
        Image(uiImage: cover).resizable().aspectRatio(contentMode: .fill)
      } else {
        Image("placeholder").resizable().aspectRatio(contentMode: .fill)
      }
    }
    .frame(width: 88, height: 88)
    .clipShape(Circle())
  }
}

/// Flo Stories (S6): artist info and album list cached when a story is saved for
/// offline (`StoryOfflineController.save`), read by the artist page when offline.
/// Lives in Application Support (StoriesKit `OfflineArtistCache`), not flo's
/// `LibraryCacheManager` (Caches, which the OS may purge and "clear cache" wipes).
final class StoryArtistOffline {
  typealias Record = OfflineArtistRecord<Artist, Album>

  static let shared = StoryArtistOffline()

  private let cache = OfflineArtistCache<Artist, Album>()
  private let queue = DispatchQueue(label: "dev.miniapps.flostories.artistcache")
  private let lock = NSLock()
  /// Every record, by artist id, read from disk once: `artistForNavigation` asks
  /// during view updates.
  private var records: [String: Record]?

  private func snapshot() -> [String: Record] {
    lock.lock()
    defer { lock.unlock() }
    if let records { return records }
    let loaded = Dictionary(cache.all().map { ($0.artistID, $0) }, uniquingKeysWith: { $1 })
    records = loaded
    return loaded
  }

  private func store(_ record: Record) {
    try? cache.save(record)
    _ = snapshot()
    lock.lock()
    records?[record.artistID] = record
    lock.unlock()
  }

  /// By id, then by name (downloaded albums carry the artist name only).
  func record(for artist: Artist) -> Record? {
    cachedRecord(artistID: artist.id) ?? record(named: artist.name)
  }

  func record(named name: String) -> Record? {
    let target = StoryResolver.fold(name)
    guard !target.isEmpty else { return nil }
    return snapshot().values.filter { StoryResolver.fold($0.name) == target }
      .max { $0.cachedAt < $1.cachedAt }
  }

  func cachedRecord(artistID: String) -> Record? {
    artistID.isEmpty ? nil : snapshot()[artistID]
  }

  /// Fetches `getArtist` + `getAlbumsByArtist` and stores them. Keeps the previous
  /// record when the album list cannot be fetched; keeps its artist when only the
  /// artist call fails.
  func refresh(artistID: String, name: String, completion: (() -> Void)? = nil) {
    guard !artistID.isEmpty else {
      completion?()
      return
    }
    let group = DispatchGroup()
    var artist: Artist?
    var albums: [Album]?
    group.enter()
    AlbumService.shared.getArtist(id: artistID) { result in
      if case .success(let a) = result { artist = a }
      group.leave()
    }
    group.enter()
    AlbumService.shared.getAlbumsByArtist(id: artistID) { result in
      if case .success(let list) = result { albums = list }
      group.leave()
    }
    group.notify(queue: queue) { [self] in
      if let albums {
        let previous = cachedRecord(artistID: artistID)
        store(
          Record(
            artistID: artistID, name: artist?.name ?? name,
            artist: artist ?? previous?.artist, albums: albums))
      }
      DispatchQueue.main.async { completion?() }
    }
  }

  /// Online visit to an artist that a saved story cached: keep the cache fresh.
  func refreshIfSaved(artist: Artist) {
    guard cachedRecord(artistID: artist.id) != nil else { return }
    refresh(artistID: artist.id, name: artist.name)
  }
}
