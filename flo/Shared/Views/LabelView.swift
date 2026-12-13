//
//  LabelView.swift
//  flo
//
//  A record label's page: the label's albums in your library sorted by catalog
//  number (the label's own timeline), its artists, and related labels.
//  Data from labelgraph (LabelService). Design: docs/labels-design.md §7.
//

import SwiftUI

struct LabelView: View {
  let labelId: String
  let name: String

  @EnvironmentObject var albumViewModel: AlbumViewModel
  @EnvironmentObject var downloadViewModel: DownloadViewModel
  @EnvironmentObject var playerViewModel: PlayerViewModel
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass

  @State private var page: LabelPage?
  @State private var failure: String?
  /// Collapsed by default. `-FLOLabelExpandLoose YES` opens it (screenshot loop).
  @State private var showLooseTracks = UserDefaults.standard.bool(forKey: "FLOLabelExpandLoose")

  private var columns: [GridItem] {
    Array(repeating: GridItem(.flexible(), spacing: 10), count: horizontalSizeClass == .regular ? 4 : 2)
  }

  var body: some View {
    Group {
      if let page {
        content(page)
      } else if let failure {
        Text(failure)
          .customFont(.subheadline)
          .foregroundColor(.secondary)
          .multilineTextAlignment(.center)
          .padding(40)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).padding(.top, 40)
      }
    }
    .navigationTitle(page?.label.name ?? name)
    .navigationBarTitleDisplayMode(.large)
    .task(id: labelId) { await load() }
  }

  private func content(_ page: LabelPage) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        if let subtitle = subtitle(page.label) {
          Text(subtitle)
            .customFont(.subheadline)
            .foregroundColor(.secondary)
            .padding(.horizontal, 16)
            .accessibilityIdentifier("labelSubtitle")
        }

        let albums = page.albums.filter { !$0.isLoose }
        let looseTracks = page.albums.filter { $0.isLoose }
        sectionHeader("In your library", count: albums.count)
        LazyVGrid(columns: columns, spacing: 10) {
          ForEach(albums) { item in
            let album = Self.album(item)
            NavigationLink {
              albumDestination(album)
            } label: {
              // The catalog number sits in the tile's own bottom padding, aligned with its title.
              AlbumsView(viewModel: albumViewModel, album: album)
                .overlay(alignment: .bottomLeading) {
                  if !item.catno.isEmpty {
                    Text(item.catno)
                      .customFont(.caption1)
                      .foregroundColor(.secondary)
                      .lineLimit(1)
                      .padding(.leading, 16)
                      .padding(.bottom, 8)
                  }
                }
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.horizontal, 10)

        if !looseTracks.isEmpty {
          looseTracksSection(looseTracks)
        }

        if !page.roster.isEmpty {
          sectionHeader("Artists", count: page.roster.count)
          VStack(alignment: .leading, spacing: 0) {
            ForEach(page.roster) { entry in
              rosterRow(entry)
              Divider().padding(.leading, 16)
            }
          }
        }

        if !page.relations.isEmpty {
          sectionHeader("Related labels", count: page.relations.count)
          VStack(alignment: .leading, spacing: 0) {
            ForEach(page.relations) { rel in
              NavigationLink {
                LabelView(labelId: rel.otherId, name: rel.otherName ?? "Label")
                  .environmentObject(albumViewModel)
                  .environmentObject(downloadViewModel)
                  .environmentObject(playerViewModel)
              } label: {
                row(title: rel.otherName ?? rel.otherId, detail: rel.type)
              }
              .buttonStyle(.plain)
              Divider().padding(.leading, 16)
            }
          }
        }
      }
      .padding(.top, 8)
      .playerBottomPadding(active: 90, inactive: 12)
    }
  }

  private static func album(_ item: LabelAlbum) -> Album {
    Album(
      id: item.ndId, name: item.name, albumArtist: item.artist, artist: item.artist,
      minYear: item.year ?? 0)
  }

  private func albumDestination(_ album: Album) -> some View {
    AlbumView(viewModel: albumViewModel)
      .environmentObject(downloadViewModel)
      .environmentObject(playerViewModel)
      .onAppear { albumViewModel.setActiveAlbum(album: album) }
  }

  /// Tracks of this label that sit in your compilation folders: listed apart, collapsed, as rows
  /// without covers (their cover is the compilation's).
  private func looseTracksSection(_ items: [LabelAlbum]) -> some View {
    DisclosureGroup(isExpanded: $showLooseTracks) {
      VStack(alignment: .leading, spacing: 0) {
        ForEach(items) { item in
          NavigationLink {
            albumDestination(Self.album(item))
          } label: {
            HStack {
              VStack(alignment: .leading, spacing: 2) {
                Text(item.name).customFont(.body).lineLimit(1)
                Text([item.artist, item.catno].filter { !$0.isEmpty }.joined(separator: " · "))
                  .customFont(.subheadline).foregroundColor(.secondary).lineLimit(1)
              }
              Spacer()
              Image(systemName: "chevron.right").font(.footnote).foregroundColor(.secondary)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          Divider()
        }
      }
    } label: {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text("On your compilations")
          .customFont(.title3).fontWeight(.bold)
          .foregroundColor(.primary)
        Text("\(items.count)")
          .customFont(.subheadline)
          .foregroundColor(.secondary)
      }
    }
    .tint(.secondary)
    .padding(.horizontal, 16)
    .accessibilityIdentifier("labelLooseTracks")
  }

  @ViewBuilder
  private func rosterRow(_ entry: LabelRosterEntry) -> some View {
    let detail = entry.albums == 1 ? "1 album" : "\(entry.albums) albums"
    if let artist = albumViewModel.artistForNavigation(name: entry.artist) {
      NavigationLink {
        ArtistDetailView(artist: artist)
          .environmentObject(albumViewModel)
          .environmentObject(playerViewModel)
          .environmentObject(downloadViewModel)
      } label: {
        row(title: entry.artist, detail: detail)
      }
      .buttonStyle(.plain)
    } else {
      row(title: entry.artist, detail: detail, chevron: false)
    }
  }

  private func row(title: String, detail: String, chevron: Bool = true) -> some View {
    HStack {
      Text(title).customFont(.body).lineLimit(1)
      Spacer()
      Text(detail).customFont(.subheadline).foregroundColor(.secondary)
      if chevron {
        Image(systemName: "chevron.right").font(.footnote).foregroundColor(.secondary)
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .contentShape(Rectangle())
  }

  private func sectionHeader(_ title: String, count: Int) -> some View {
    HStack(alignment: .firstTextBaseline) {
      Text(title).customFont(.title3).fontWeight(.bold)
      Text("\(count)").customFont(.subheadline).foregroundColor(.secondary)
    }
    .padding(.horizontal, 16)
  }

  private func subtitle(_ label: LabelInfo) -> String? {
    var parts: [String] = []
    if let type = label.type, !type.isEmpty { parts.append(type) }
    if let country = label.country, !country.isEmpty { parts.append(country) }
    if let begin = label.begin, !begin.isEmpty {
      let from = String(begin.prefix(4))
      if let end = label.end, !end.isEmpty {
        parts.append("\(from)–\(end.prefix(4))")
      } else {
        parts.append("since \(from)")
      }
    }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }

  private func load() async {
    do {
      let fetched = try await LabelService.shared.label(id: labelId)
      page = fetched
      failure = nil
    } catch LabelServiceError.notFound {
      failure = "None of this label's albums are in your library."
    } catch {
      failure = "Can't reach the label server.\nIt's on the tailnet: check Tailscale is on."
    }
  }
}

/// The album header's label line: "Warp · WARP21", tappable. Renders nothing when the
/// album has no MusicBrainz label or the label server is unreachable (labels are optional).
struct AlbumLabelLine: View {
  let albumId: String

  @EnvironmentObject var albumViewModel: AlbumViewModel
  @EnvironmentObject var downloadViewModel: DownloadViewModel
  @EnvironmentObject var playerViewModel: PlayerViewModel
  @State private var labels: [LabelRef] = []

  var body: some View {
    HStack(spacing: 6) {
      ForEach(Array(labels.enumerated()), id: \.element.id) { index, label in
        if index > 0 {
          Text("/").customFont(.subheadline).foregroundColor(.secondary)
        }
        NavigationLink {
          LabelView(labelId: label.id, name: label.name)
            .environmentObject(albumViewModel)
            .environmentObject(downloadViewModel)
            .environmentObject(playerViewModel)
        } label: {
          Text(label.catno.isEmpty ? label.name : "\(label.name) · \(label.catno)")
            .customFont(.subheadline)
            .fontWeight(.medium)
            .foregroundColor(.accentColor)
            .lineLimit(1)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("albumLabelLink")
      }
    }
    .task(id: albumId) {
      labels = (try? await LabelService.shared.labels(forAlbum: albumId)) ?? []
    }
  }
}

/// Preferences: where labelgraph lives. Empty means the tailnet default.
struct LabelServerSection: View {
  @AppStorage(UserDefaultsKeys.labelgraphURL) private var url: String = ""

  var body: some View {
    Section(
      header: Text("Record Labels"),
      footer: Text("labelgraph on the tower, reached over Tailscale. Leave empty for \(LabelService.defaultBaseURL).")
    ) {
      TextField(LabelService.defaultBaseURL, text: $url)
        .keyboardType(.URL)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .accessibilityIdentifier("labelgraphURLField")
    }
  }
}
