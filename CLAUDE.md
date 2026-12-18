# Flo Stories

A native SwiftUI Navidrome client with **stories**: long-form Markdown pieces with album cards that play from the user's own library, work offline, and bring the reader back to the same paragraph. Built for the subway: read, play, explore the artist, come back.

- State, open questions and the history of each slice: `HANDOFF.md`. Read it before you start.
- The workspace rules in `../CLAUDE.md` also apply: the `miniapp-quality` definition of done, simulator proof, no pushes to `main`, and the release command handed to the user.
- Design docs from other sessions: `docs/`. Stage files by name, never `git add -A`.

## Relation to flo: a hard fork

We forked [kepelet/flo](https://github.com/kepelet/flo) (MIT) at upstream `develop` `3922f15` (2026-09-29). **We don't merge back, and nothing we change has to stay mergeable.** Redesign freely. The only link to upstream is taking its fixes one commit at a time (see "Upstream intake" below).

- The `upstream` remote is fetch-only (its push URL is `DISABLED`). Never open PRs or issues on kepelet/flo.
- Never `git merge upstream/...` or rebase onto upstream. That would bring back upstream's identity (bundle ID `com.penerbangwalet.flo`, Watch app, fastlane signing), its CI and its design.
- `.wiki/` is upstream's generated documentation as of `ca890aa` (2026-07). Use it for flo's original internals (player, persistence, networking), not as a picture of this app. Where it differs from the code, the code wins. For example, it says there are no tests.
- `fastlane/`, `Gemfile*`, `.github/workflows/ios-deployment.yml` and `cliff.toml` are upstream release tooling that we don't use. We release with `Tools/build-ipa.sh` and `Tools/release.sh` (sideload, see `miniapp-sideload`).

## Architecture

### Inherited from flo (still true unless we change it)

- **Pragmatic MVVM with singletons.** Views → `ObservableObject` view models → `.shared` services (`APIManager`, `AuthService`, `AlbumService`, `CoreDataManager`, `PlaybackService`, `StreamCacheManager`). `PlayerViewModel.shared` must stay a single instance: the audio session, remote commands and Now Playing info are global.
- **Two server APIs.** Navidrome's native REST API (`NDEndpointRequest`, Bearer token in `X-ND-Authorization`) serves metadata: albums, artists, playlists, songs. Subsonic (`SubsonicEndpointRequest`, token query string) serves streaming, downloads, cover art, starring and radios. All HTTP goes through `APIManager`. Endpoints are in `Shared/Utils/Constants.swift`, and preferences go only through `UserDefaultsManager`.
- **Persistence.** Core Data (`flo.xcdatamodeld`: queue, songs, playlists, cache, history) is used as a plain object store. `CoreDataManager.inMemoryContainer()` gives tests a store. JSON library cache: `LibraryCacheManager`. Credentials: Keychain (on Catalyst, a file-backed store with `0600` permissions).
- **Two kinds of local audio.** Downloads are explicit and permanent (`Media/<Artist>/<Album>/<n> <title>.<ext>`, `SongEntity.fileURL`). The stream cache is implicit (`Caches/StreamCache/<id>_<bitrate>`, LRU, prefetches only the next track). `AlbumService.getStreamUrl` prefers a downloaded file.
- **Async style.** Mostly completion handlers with `Result`, then a hop back to the main thread. The player uses Combine. New code may use async/await, especially in StoriesKit.
- **Dependencies:** Alamofire, KeychainAccess, Nuke, Pulse. Think twice before adding one.

### Ours

- **`Packages/StoriesKit`**: a local Swift package for all story logic: the Markdown format (`StoryParser`), resolving embeds against the library (`StoryResolver`, by artist + title, **never by Navidrome IDs**, which change when files are re-tagged), sync from the tower (`StorySync`, `StoryFeed`), offline saving (`StoryOffline`, `OfflineArtistCache`), reading position, and the listening log (`ListeningLog`, `ListeningRecords`, `ListeningStats`). New logic goes here, with `swift test`. That keeps edits to `project.pbxproj` rare.
- **App-side screens:** `Navigation/StoriesView.swift` (list and reader, reached from Home, not a tab), `Navigation/LovedView.swift` ("What I loved"), `Shared/Views/LabelView.swift` and `Shared/Services/LabelService.swift` (record labels from `labelgraph` on the tower).
- **Hooks into flo code:** `PlayerViewModel` (listening events, story play context, the "Back to story" pill), `NetworkMonitor` (`ForceOffline`, plus our fix for the probe timeout), `AuthViewModel`/`AuthService`/`KeychainManager` (stay logged in: silent re-login, offline session restore), `DownloadViewModel`/`AlbumViewModel` (saving a story for offline).
- **Servers on the tower** (see the `miniapp-unraid-sync` skill and `HANDOFF.md`): stories server, `labelgraph`, `listenlog`. The app must keep working when they can't be reached.
- **DEBUG launch args** (`-FLO…`, compiled out of Release) drive flows without taps: `FLOStoryAutoOpen`, `FLOStoryScrollTo`, `FLOStoryAutoPlay`, `FLOForceOffline`, `FLOExpireSession`, `FLOUITest`, … To list them all: `grep -rhoE '"FLO[A-Za-z]+"' flo | sort -u`.

### Traps in flo code

- Tabs are defined 4–5 times in `ContentView.swift`. Avoid adding a tab, or change every definition.
- `_playFromLocal`, the queue's `isFromLocal` and the download state are three overlapping ideas of "local" in `PlayerViewModel`, and they don't always agree.
- `getAllSongs`, `getAlbum` and `getAlbumsByArtist` fetch the whole library (`_start=0,_end=0`). This gets slow on big libraries.
- Downloaded *playlists* can't stream offline (FIXME in `AlbumService`).
- Preferences has dead `if false` sections and experimental toggles. Check that a setting is real before relying on it.
- "Optimize local storage" wipes every download and the queue.
- `AuthService.login` hides the password from Pulse logs with a regex. If the login response changes, update the regex too.
- IDE "Cannot find type … in scope" errors are SourceKit noise. Trust `xcodebuild`.

## Build, test, run

- `Tools/sim.sh [--no-build] [--shot NAME] [-- launch args]`: build, install, launch and screenshot to `docs/screens/NAME.png`.
- `xcodebuild test -project flo.xcodeproj -scheme flo -destination 'id=<sim>'` runs `floTests` (unit) and `floUITests` (one XCUITest per Flo Stories flow, about 2 min, no tower or login needed). `cd Packages/StoriesKit && swift test` runs the package tests.
- The bundle ID `dev.miniapps.flostories` starts logged out. The user logs in. Never ask for the password.

## Upstream intake

Run this every couple of weeks, when upstream publishes a release, or when the user asks:

1. `Tools/upstream-intake.sh` fetches upstream and lists every commit, on any upstream branch, that has no row in `UPSTREAM.md`. Each commit gets a hint (`CANDIDATE` for `fix`/`perf`/`security`) and the list of files that overlap with our changes.
2. Decide each commit, and add a row to `UPSTREAM.md` even for a skip. Take bug fixes, crash fixes, performance work, security fixes and Navidrome/Subsonic API compatibility. Skip CI, fastlane, App Store, Watch and IAP changes, and features that clash with our design. Read the diff, not just the subject.
3. To take commits, branch from `main` (`intake/YYYY-MM-DD`) and run `git cherry-pick -x <sha>` (`-x` records the source). If a commit conflicts with our code, or only part of it applies, **port** it by hand and name the upstream hash in our commit message.
4. Meet the same bar as any change: unit and UI tests pass, the affected flow works in the simulator, and every row is filled in (`Ours` = our commit hash). Then merge to `main`. Each taken fix gets a test in our suites whenever it can.
5. Upstream's `develop` is its public beta, and short-lived `fix/*` branches are often where fixes appear first. The script reads every upstream branch, so you may see a fix before upstream merges it.
