//
//  HomeView.swift
//  flo
//
//  Created by rizaldy on 08/06/24.
//

import StoriesKit
import SwiftUI

struct HomeView: View {
  @ObservedObject var viewModel: AuthViewModel
  @ObservedObject private var networkMonitor = NetworkMonitor.shared
  @State private var showLoginSheet: Bool = false
  /// Debug: `-FLOStoryAutoOpen YES` opens the first story on launch (screenshot loop).
  private static var didAutoOpenStory = false
  /// Debug: `-FLOLabelAutoOpen <labelgraph id>` or `-FLOAlbumAutoOpen "<id>|<name>|<artist>"` opens that screen
  /// on launch (label screenshot loop, see docs/labels-design.md).
  @State private var autoOpenLabelScreen: Bool = false

  @ViewBuilder
  private var labelAutoOpenDestination: some View {
    if let labelId = UserDefaults.standard.string(forKey: "FLOLabelAutoOpen") {
      LabelView(labelId: labelId, name: "Label")
        .environmentObject(albumViewModel)
        .environmentObject(playerViewModel)
        .environmentObject(downloadViewModel)
    } else if let spec = UserDefaults.standard.string(forKey: "FLOAlbumAutoOpen") {
      // "<id>|<name>|<artist>": the header shows what a real navigation would pass.
      let parts = spec.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
      let album = Album(
        id: parts[0], name: parts.count > 1 ? parts[1] : "",
        albumArtist: parts.count > 2 ? parts[2] : "", artist: parts.count > 2 ? parts[2] : "")
      AlbumView(viewModel: albumViewModel)
        .environmentObject(playerViewModel)
        .environmentObject(downloadViewModel)
        .onAppear { albumViewModel.setActiveAlbum(album: album) }
    }
  }

  @EnvironmentObject var floooViewModel: FloooViewModel
  @EnvironmentObject var albumViewModel: AlbumViewModel
  @EnvironmentObject var playerViewModel: PlayerViewModel
  @EnvironmentObject var downloadViewModel: DownloadViewModel
  @EnvironmentObject var libraryRouter: LibraryRouter

  private enum ConnectionState {
    case online
    case offline
    case expired
    case freshInstall
  }

  private var connectionState: ConnectionState {
    if viewModel.isLoggedIn {
      // Green only when the server is actually reachable; the dot must not
      // claim online while every request is failing.
      return networkMonitor.isServerReachable ? .online : .offline
    } else if hasConfiguredServer() {
      return .expired
    } else {
      return .freshInstall
    }
  }

  private var statusColor: Color {
    switch connectionState {
    case .online:
      return .green
    case .offline, .expired:
      return .orange
    case .freshInstall:
      return .red
    }
  }

  /// Read by the live-server UI tests (`home-connection`), and by VoiceOver.
  private var connectionLabel: String {
    switch connectionState {
    case .online: return "online"
    case .offline: return "offline"
    case .expired: return "expired"
    case .freshInstall: return "fresh-install"
    }
  }

  private func hasConfiguredServer() -> Bool {
    UserDefaults.standard.string(forKey: "serverURL") != nil
  }

  private func shouldShowLoginSheet() -> Binding<Bool> {
    Binding(
      get: {
        showLoginSheet && !viewModel.isLoggedIn
      },
      set: { newValue in
        showLoginSheet = newValue
      }
    )
  }

  private func homeContentWidth(for availableWidth: CGFloat) -> CGFloat {
    let horizontalPadding: CGFloat = 32
    let baseWidth = max(availableWidth - horizontalPadding, 0)

    if UIDevice.current.userInterfaceIdiom == .pad {
      return min(baseWidth, 700)
    }

    return baseWidth
  }

  private var mainContent: some View {
    GeometryReader { rootGeometry in
      let contentWidth = homeContentWidth(for: rootGeometry.size.width)
      let horizontalInset = max((rootGeometry.size.width - contentWidth) / 2, 16)

      VStack(spacing: 0) {
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            HStack {
              Text("")
                .font(.system(size: 32))
                .foregroundColor(.primary)
                .fontWeight(.bold)
                .padding(.vertical)
              Spacer()
              Menu {
                Button(action: {
                  showLoginSheet = true
                }) {
                  if !viewModel.isLoggedIn {
                    Text("Login")
                  } else {
                    Text("Logged in as \(viewModel.user?.name ?? "")")
                  }
                }.disabled(viewModel.isLoggedIn)
                if viewModel.isLoggedIn {
                  Button(action: {
                    viewModel.logout()
                  }) {
                    Text("Logout")
                  }
                }
              } label: {
                ZStack {
                  Image(systemName: "person.crop.circle.fill")
                    .font(.largeTitle)
                    .foregroundColor(.accentColor)

                  Circle()
                    .fill(statusColor)
                    .frame(width: 10, height: 10)
                    .offset(x: 12, y: -12)
                }
              }
              .accessibilityIdentifier("home-connection")
              .accessibilityValue(connectionLabel)
            }

            NavigationLink(value: StoryRoute.list) {
              StatCard(
                title: "Stories",
                value: "Read & listen",
                icon: "book.pages",
                color: .orange,
                isWide: true,
                showArrow: true
              )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home-stories")

            LovedHomeCard()

            Text("Listening Activity (all time)").customFont(.title2).fontWeight(.bold)
              .multilineTextAlignment(.leading)

            let statCardSpacing: CGFloat = rootGeometry.size.width <= 390 ? 8 : 16

            HStack(alignment: .top, spacing: statCardSpacing) {
              StatCard(
                title: "Total Listens",
                value: floooViewModel.totalPlay.description,
                icon: "headphones",
                color: .purple
              )

              topArtistCard
            }

            HStack(alignment: .top, spacing: 16) {
              topAlbumCard
            }

            if floooViewModel.stats?.hasTopGenre == true {
              HStack(alignment: .top, spacing: 16) {
                topGenreCard
              }
            }

            HStack(spacing: 16) {
              StatCard(
                title: "Experimental",
                value: "More data is cooking soon",
                icon: "chart.pie",
                color: .indigo,
                isWide: false,
                showArrow: false
              )
            }
            Text(
              "This stat is generated on-device (once every session) and no data is stored or shared with a third party — #selfhosting, baby!"
            )
            .frame(maxWidth: .infinity)
            .multilineTextAlignment(.center)
            .customFont(.caption1)
            .lineSpacing(2)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, horizontalInset)
          .padding(.bottom, playerContentBottomPadding(viewModel: playerViewModel, iPhoneActive: 100, iPhoneInactive: 12))
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
    .onAppear {
      self.floooViewModel.getListeningHistory()
      if viewModel.isLoggedIn {
        self.albumViewModel.getArtists()
        self.albumViewModel.fetchAlbums()
      }
    }
  }

  @ViewBuilder
  private var topArtistCard: some View {
    let artistName = floooViewModel.stats?.topArtist ?? "N/A"
    let canNavigate = viewModel.isLoggedIn && floooViewModel.stats?.hasNavigableTopArtist == true
    let artist =
      canNavigate
      ? albumViewModel.artistForNavigation(name: artistName)
      : nil

    if let artist {
      NavigationLink {
        ArtistDetailView(artist: artist)
          .environmentObject(albumViewModel)
          .environmentObject(playerViewModel)
          .environmentObject(downloadViewModel)
      } label: {
        StatCard(
          title: "Top Artist",
          value: artistName,
          icon: "music.mic",
          color: .blue,
          showArrow: true
        )
      }
      .buttonStyle(.plain)
    } else {
      StatCard(
        title: "Top Artist",
        value: artistName,
        icon: "music.mic",
        color: .blue
      )
    }
  }

  @ViewBuilder
  private var topGenreCard: some View {
    let genreName = floooViewModel.stats?.topGenre ?? "N/A"
    let canNavigate = viewModel.isLoggedIn && floooViewModel.stats?.hasTopGenre == true && !genreName.isEmpty && genreName != "N/A"
    if canNavigate {
      NavigationLink {
        GenreAlbumsView(genre: Genre(name: genreName))
          .environmentObject(albumViewModel)
          .environmentObject(playerViewModel)
          .environmentObject(downloadViewModel)
      } label: {
        StatCard(
          title: "Top Genre",
          value: genreName,
          icon: "guitars",
          color: .orange,
          isWide: true,
          showArrow: true
        )
      }
      .buttonStyle(.plain)
    } else {
      StatCard(
        title: "Top Genre",
        value: genreName,
        icon: "guitars",
        color: .orange,
        isWide: true
      )
    }
  }

  @ViewBuilder
  private var topAlbumCard: some View {
    let albumName = floooViewModel.stats?.topAlbum ?? "N/A"
    let albumArtist = floooViewModel.stats?.topAlbumArtist ?? "N/A"
    let canNavigate = viewModel.isLoggedIn && floooViewModel.stats?.hasNavigableTopAlbum == true
    let album =
      canNavigate
      ? albumViewModel.albumForNavigation(
        id: floooViewModel.stats?.topAlbumId ?? "",
        name: albumName,
        artist: albumArtist
      )
      : nil

    if let album {
      NavigationLink {
        AlbumView(viewModel: albumViewModel)
          .environmentObject(playerViewModel)
          .environmentObject(downloadViewModel)
          .onAppear {
            albumViewModel.setActiveAlbum(album: album)
          }
      } label: {
        StatCard(
          title: "Top Album",
          value: albumName,
          subtitle: albumArtist,
          icon: "record.circle",
          color: .pink,
          isWide: true,
          showArrow: true
        )
      }
      .buttonStyle(.plain)
    } else {
      StatCard(
        title: "Top Album",
        value: albumName,
        subtitle: albumArtist,
        icon: "record.circle",
        color: .pink,
        isWide: true
      )
    }
  }

  private var loginContent: some View {
    Login(viewModel: viewModel, showLoginSheet: $showLoginSheet)
      .onDisappear {
        if viewModel.isLoggedIn {
          self.floooViewModel.checkScanStatus()
        }
      }
  }

  var body: some View {
    NavigationStack(path: $libraryRouter.homePath) {
      Group {
        if UIDevice.current.userInterfaceIdiom == .pad {
          AnyView(
            mainContent.fullScreenCover(isPresented: shouldShowLoginSheet()) {
              loginContent
            })
        } else {
          AnyView(
            mainContent.sheet(isPresented: shouldShowLoginSheet()) {
              loginContent
            })
        }
      }
      .navigationDestination(for: LibraryDestination.self) { destination in
        LibraryDestinationView(
          destination: destination,
          albumViewModel: albumViewModel,
          playerViewModel: playerViewModel,
          downloadViewModel: downloadViewModel
        )
      }
      .navigationDestination(for: Genre.self) { genre in
        GenreAlbumsView(genre: genre)
          .environmentObject(albumViewModel)
          .environmentObject(playerViewModel)
          .environmentObject(downloadViewModel)
      }
      .navigationDestination(for: StoryRoute.self) { route in
        StoryRouteView(route: route)
      }
      .navigationDestination(isPresented: $autoOpenLabelScreen) {
        labelAutoOpenDestination
      }
      .onAppear {
        #if DEBUG
          // `-FLOStoryAutoOpen YES` opens the first story, `-FLOStoryAutoOpen list` the list.
          let autoOpen = UserDefaults.standard.string(forKey: "FLOStoryAutoOpen")
          // Once per launch: more than one HomeView can appear (tab variants).
          if (autoOpen == "list" || UserDefaults.standard.bool(forKey: "FLOStoryAutoOpen"))
            && !Self.didAutoOpenStory
          {
            Self.didAutoOpenStory = true
            if autoOpen == "list" {
              libraryRouter.homePath.append(StoryRoute.list)
            } else if let story = StoryFeed.shared.stories.first {
              libraryRouter.homePath.append(StoryRoute.list)
              libraryRouter.homePath.append(StoryRoute.reader(storyId: story.id))
            }
          }
          if (UserDefaults.standard.string(forKey: "FLOLabelAutoOpen") != nil
            || UserDefaults.standard.string(forKey: "FLOAlbumAutoOpen") != nil) && !autoOpenLabelScreen
          {
            autoOpenLabelScreen = true
          }
          // `-FLOOpenLogin YES` opens the login sheet when logged out (prefill check).
          if UserDefaults.standard.bool(forKey: "FLOOpenLogin") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
              if !viewModel.isLoggedIn { showLoginSheet = true }
            }
          }
        #endif
      }
      #if targetEnvironment(macCatalyst)
        .catalystAwareNavigationTitle("Home")
      #endif
    }
  }
}

struct HomeViewPreviews_Previews: PreviewProvider {
  @StateObject static var viewModel: AuthViewModel = AuthViewModel()
  @StateObject static var floooViewModel: FloooViewModel = FloooViewModel()
  @StateObject static var albumViewModel: AlbumViewModel = AlbumViewModel()
  @StateObject static var playerViewModel: PlayerViewModel = PlayerViewModel()
  @StateObject static var downloadViewModel: DownloadViewModel = DownloadViewModel()

  static var previews: some View {
    HomeView(viewModel: viewModel)
      .environmentObject(floooViewModel)
      .environmentObject(albumViewModel)
      .environmentObject(playerViewModel)
      .environmentObject(downloadViewModel)
      .environmentObject(LibraryRouter())
  }
}
