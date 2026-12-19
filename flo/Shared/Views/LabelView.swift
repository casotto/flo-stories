//
//  LabelView.swift
//  flo
//
//  A record label's page: the label's albums in your library sorted by catalog
//  number (the label's own timeline), its artists, and related labels.
//  Data from labelgraph (LabelService). Design: docs/labels-design.md §7.
//

import NukeUI
import StoriesKit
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

        if let about = page.label.about, !about.text.isEmpty {
          LabelAboutView(about: about)
            .padding(.horizontal, 16)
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

/// Library → Labels: every record label with albums in your library, like Artists.
/// Rows by default. `-FLOLabelsLayout grid` (DEBUG) shows the cover-mosaic variant, for
/// comparing designs (docs/labels-library.md).
struct LabelsListView: View {
  @EnvironmentObject var albumViewModel: AlbumViewModel
  @EnvironmentObject var downloadViewModel: DownloadViewModel
  @EnvironmentObject var playerViewModel: PlayerViewModel

  @State private var labels: [LabelSummary] = []
  @State private var failure: String?
  @State private var loaded = false
  @State private var query = ""
  @AppStorage("labelsListOrder") private var orderRaw = LabelListOrder.mostAlbums.rawValue

  private var order: LabelListOrder { LabelListOrder(rawValue: orderRaw) ?? .mostAlbums }

  private var useGrid: Bool {
    #if DEBUG
      return UserDefaults.standard.string(forKey: "FLOLabelsLayout") == "grid"
    #else
      return false
    #endif
  }

  private var shown: [LabelSummary] {
    LabelList.arrange(labels, query: query, order: order, name: \.name, albums: \.albums)
  }

  var body: some View {
    VStack(spacing: 0) {
      InlineSearchField(text: $query)
        .padding(.horizontal)
        .padding(.top, 8)
      Group {
        if let failure, labels.isEmpty {
          Text(failure)
            .customFont(.subheadline)
            .foregroundColor(.secondary)
            .multilineTextAlignment(.center)
            .padding(40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("labels.failure")
        } else if !loaded {
          ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if useGrid {
          grid
        } else {
          list
        }
      }
    }
    .navigationTitle("Labels")
    .toolbar {
      Menu {
        Picker("Sort labels by", selection: $orderRaw) {
          ForEach(LabelListOrder.allCases) { Text($0.title).tag($0.rawValue) }
        }
      } label: {
        Label(order.title, systemImage: "arrow.up.arrow.down")
      }
      .accessibilityIdentifier("labels.order")
    }
    .task { await load() }
    .refreshable {
      LabelService.shared.forgetLabelList()
      await load()
    }
  }

  private var list: some View {
    List {
      Text(summaryLine)
        .customFont(.caption1)
        .foregroundColor(.secondary)
        .listRowSeparator(.hidden)
      ForEach(shown) { label in
        NavigationLink {
          destination(label)
        } label: {
          HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
              Text(label.name).customFont(.body).lineLimit(1)
              Text(detail(label))
                .customFont(.caption1)
                .foregroundColor(.secondary)
                .lineLimit(1)
            }
            Spacer()
            Text("\(label.albums)")
              .customFont(.subheadline)
              .monospacedDigit()
              .foregroundColor(.secondary)
          }
          .padding(.vertical, 2)
        }
        .accessibilityIdentifier("labels.row")
      }
    }
    .listStyle(.plain)
    .playerBottomPadding(active: 90, inactive: 0)
  }

  private var grid: some View {
    ScrollView {
      LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 16) {
        ForEach(shown) { label in
          NavigationLink {
            destination(label)
          } label: {
            VStack(alignment: .leading, spacing: 4) {
              LabelMosaic(labelId: label.id)
              Text(label.name).customFont(.subheadline).fontWeight(.bold).lineLimit(1)
              Text(label.albums == 1 ? "1 album" : "\(label.albums) albums")
                .customFont(.caption1).foregroundColor(.secondary)
            }
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("labels.row")
        }
      }
      .padding()
      .playerBottomPadding(active: 90, inactive: 12)
    }
  }

  private var summaryLine: String {
    let total = labels.count
    return query.isEmpty ? "\(total) labels · sorted by \(order.title.lowercased())" : "\(shown.count) of \(total) labels"
  }

  private func detail(_ label: LabelSummary) -> String {
    var parts: [String] = []
    if let type = label.type, !type.isEmpty, type != "Original Production" { parts.append(type) }
    parts.append(label.artists == 1 ? "1 artist" : "\(label.artists) artists")
    return parts.joined(separator: " · ")
  }

  private func destination(_ label: LabelSummary) -> some View {
    LabelView(labelId: label.id, name: label.name)
      .environmentObject(albumViewModel)
      .environmentObject(downloadViewModel)
      .environmentObject(playerViewModel)
  }

  private func load() async {
    do {
      labels = try await LabelService.shared.allLabels()
      failure = nil
    } catch {
      failure = "Can't reach the label server.\nIt's on the tailnet: check Tailscale is on."
    }
    loaded = true
  }
}

/// Four covers from a label's albums in a 2×2 square (grid variant of the Labels list).
private struct LabelMosaic: View {
  let labelId: String
  @EnvironmentObject var albumViewModel: AlbumViewModel
  @State private var ids: [String] = []

  var body: some View {
    GeometryReader { geo in
      let side = geo.size.width / 2
      LazyVGrid(columns: [GridItem(.fixed(side), spacing: 0), GridItem(.fixed(side), spacing: 0)], spacing: 0) {
        ForEach(0..<4, id: \.self) { i in
          Group {
            if i < ids.count {
              LazyImage(url: URL(string: albumViewModel.getAlbumCoverArt(id: ids[i], albumCover: ""))) { state in
                if let image = state.image {
                  image.resizable().aspectRatio(contentMode: .fill)
                } else {
                  Color.gray.opacity(0.15)
                }
              }
            } else {
              Color.gray.opacity(0.1)
            }
          }
          .frame(width: side, height: side)
          .clipped()
        }
      }
    }
    .aspectRatio(1, contentMode: .fit)
    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    .task(id: labelId) {
      guard ids.isEmpty, let page = try? await LabelService.shared.label(id: labelId) else { return }
      ids = Array(page.albums.filter { !$0.isLoose }.prefix(4).map(\.ndId))
    }
  }
}

/// Under the label's subtitle: three lines of text with "More". Expanded, the full text,
/// optional notes from a second source, and links out. The source is always named.
struct LabelAboutView: View {
  let about: LabelAbout
  @State private var expanded = UserDefaults.standard.bool(forKey: "FLOLabelAboutExpanded")

  /// Short texts need no "More": the whole thing fits in the collapsed lines.
  private var needsMore: Bool {
    about.text.count > 160 || Self.paragraphs(about.text).count > 1 || !(about.notes ?? "").isEmpty || !(about.links ?? []).isEmpty
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      // Collapsed: the first paragraph, three lines. Expanded: every paragraph, spaced.
      let paragraphs = Self.paragraphs(about.text)
      ForEach(Array((expanded ? paragraphs : Array(paragraphs.prefix(1))).enumerated()), id: \.offset) { _, paragraph in
        Text(paragraph)
          .customFont(.subheadline)
          .foregroundColor(.primary.opacity(0.85))
          .lineLimit(expanded ? nil : 3)
          .fixedSize(horizontal: false, vertical: true)
      }

      if expanded {
        sourceLine(about.source, about.sourceUrl)
        if let notes = about.notes, !notes.isEmpty {
          ForEach(Array(Self.paragraphs(notes).enumerated()), id: \.offset) { _, paragraph in
            Text(paragraph)
              .customFont(.subheadline)
              .foregroundColor(.primary.opacity(0.85))
              .fixedSize(horizontal: false, vertical: true)
          }
          sourceLine(about.notesSource ?? "", about.notesSourceUrl)
        }
        if let links = about.links, !links.isEmpty {
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
              ForEach(links, id: \.kind) { link in
                if let url = Self.webURL(link.url) {
                  Link(destination: url) {
                    Text(Self.title(link.kind))
                      .customFont(.caption1)
                      .fontWeight(.semibold)
                      .padding(.horizontal, 12)
                      .padding(.vertical, 7)
                      .overlay(Capsule().stroke(Color.accentColor, lineWidth: 1.2))
                  }
                }
              }
            }
          }
        }
      }

      if needsMore {
        Button(expanded ? "Less" : "More") {
          withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
        }
        .customFont(.subheadline)
        .fontWeight(.semibold)
        .foregroundColor(.accentColor)
        .frame(minHeight: 32)
        .accessibilityIdentifier("label.about.more")
      } else {
        sourceLine(about.source, about.sourceUrl)
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("label.about")
  }

  @ViewBuilder
  private func sourceLine(_ source: String, _ url: String?) -> some View {
    if !source.isEmpty {
      if let u = url.flatMap(Self.webURL) {
        Link("From \(source)", destination: u)
          .customFont(.caption1)
          .foregroundColor(.secondary)
      } else {
        Text("From \(source)").customFont(.caption1).foregroundColor(.secondary)
      }
    }
  }

  /// Links come from third-party data (MusicBrainz URL relations): only plain web links
  /// open, never other schemes (tel:, sms:, app deep links).
  static func webURL(_ raw: String) -> URL? {
    guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
      scheme == "https" || scheme == "http", let host = url.host, !host.isEmpty
    else { return nil }
    return url
  }

  /// Paragraphs split on newlines; bullet lines ("• …") stay together as one block.
  static func paragraphs(_ text: String) -> [String] {
    var out: [String] = []
    for line in text.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty {
      if line.hasPrefix("•"), let last = out.last, last.hasPrefix("•") || last.contains("\n•") {
        out[out.count - 1] = last + "\n" + line
      } else {
        out.append(line)
      }
    }
    return out
  }

  static func title(_ kind: String) -> String {
    switch kind {
    case "official site": return "Website"
    case "bandcamp": return "Bandcamp"
    case "discogs": return "Discogs"
    case "wikidata": return "Wikidata"
    default: return kind.capitalized
    }
  }
}
