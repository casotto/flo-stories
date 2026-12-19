# Handoff: Flo Stories (written 2026-12-12)

Flo Stories is a fork of [flo](https://github.com/kepelet/flo) (MIT, a native SwiftUI Navidrome client) that adds **stories**: long-form text with album cards that play from the user's own Navidrome library, work offline, and bring the reader back to where they were. The idea comes from Bandcamp Daily's [Best Albums of 2026](https://daily.bandcamp.com/best-of-2026/the-best-albums-of-2026). Background and the user's original words: `../prompt.md`, `../HANDOFF.md`.

**Use case to optimise for:** on the subway, offline. Read a story → tap play on an album → like it → open the artist → listen more → come back to the same paragraph. Later: look back at what was skipped, repeated and loved.

## State (updated 2026-12-13, after waves 0–3)

| | |
|---|---|
| Repo | `/Users/mcasotto/ios_app/flo-stories`, branch `main`, commit `35eac86` (local, **not pushed**). Remotes: `origin` = casotto/flo-stories (released 0.1.0 = the old single-story build), `upstream` = kepelet/flo. |
| App identity | `dev.miniapps.flostories`, display name "Flo Stories". No Watch app; CarPlay code stays, the sideload signature asks for no entitlements. |
| Done and merged (all verified in the simulator, screenshots in `docs/screens/`) | W0 `Packages/StoriesKit` (105 `swift test` tests). S5a Markdown story format, bundled `best-albums-2026` (18 albums). S5b stories server on the tower. S7 sync from the server (cache, ETag, offline fallback, server URL in Preferences, link allowlist). S4 listening log (JSONL, start/skip/complete/repeat, story attribution). S8 "What I loved" (Home card). S2 Save for offline + progress ring + `-FLOForceOffline`. S6 artist pages offline. S3 reading position + "Back to story" pill. Two independent code reviews, findings fixed (`bd4cf41`, `0cb29c2`). |
| Fixed upstream bug | `NetworkMonitor` probe timeout overrode every successful probe after 3 s (`35eac86`): status dot orange, and story cards / artist pages showed their offline state while online. |
| Not verified | Anything on the phone. The tailnet https server URL (the Mac is not on the tailnet). Saving a whole story: downloads to the simulator on this Mac stall around 25 MB, so every test saved one album (`-FLOStorySaveOnly inferno`). Manual scroll restore mid-paragraph; iPad pill placement. |
| Known gaps | No closing listening event for the song playing when the app is killed. No "un-save" for a story (its downloads and artist cache stay). `story:` links render as plain text (no story-to-story navigation yet). The pill shows while paused if the queue came from a story; Back from the reader after the pill goes to the Stories list. Stories setting sits at the top of Preferences (user to confirm). |
| Music | 18 of 20 Bandcamp-list albums in Navidrome; missing Memorials *All Clouds Bring Not Rain*, Weird Nightmare *Hoopla*. |
| Simulators | Base iPhone 18 Pro `E7A57514…` (logged in) and clones `flo-S2` `A16DB541…` (Inferno downloaded), `flo-S4` `4DA7ED6D…`, `flo-S8` `4CF08448…` (all logged in), `flo-S5a` `4131725B…` (logged out). |

## Loops and tools

- `Tools/sim.sh [--no-build] [--shot NAME] [--wait S] [-- launch args]`: build (local ad-hoc signing, so Keychain works), install, launch, screenshot to `docs/screens/NAME.png`. Read the PNG to see the screen.
- DEBUG-only launch args (compiled out of Release): `-FLOStoryAutoOpen YES`, `-FLOStoryScrollTo <folded title>` (e.g. `bitknot`, `inferno`), `-FLOStoryAutoPlay <folded title>`. Use them in place of taps. **Relaunch without AutoPlay afterwards**: the simulator plays through the Mac's speakers.
- The simulator viewer is `DeviceHub.app` inside Xcode (Xcode 27 has no Simulator.app). Simulator: iPhone 18 Pro `E7A57514-C253-458C-9E3A-CA1FD206C3C7`.
- **The new bundle ID starts logged out.** The user logs in themselves (LAN `http://192.168.1.10:4533`, or `https://music.baramvino.com`). Never ask for the password.
- Tests (2026-12-18): `xcodebuild test -project flo.xcodeproj -scheme flo -destination 'id=<sim>'` runs `floTests` (309 unit) and `floUITests` (7 XCUITests, about 2 min); StoriesKit: `cd Packages/StoriesKit && swift test` (115). UI tests launch with `-FLOUITest YES` (DEBUG only: logs out, animations off) and a dead stories server `-FLOStoriesServerURL http://127.0.0.1:9`, so they never need the tower or a login. Add one UI test per new user flow in `floUITests/FloStoriesUITests.swift`.
- Live tests (2026-12-18): `Tools/live-tests.sh` runs `FloLiveServerUITests` against the real tower on the `flo-live` simulator, which the user logged in to once (`Tools/live-tests.sh --login`; LAN `http://192.168.1.10:4533`, because Sophos on this Mac breaks the simulator's DNS for `music.baramvino.com`). Never run `floTests` or the `-FLOUITest` UI tests on `flo-live`: they overwrite the server URL / delete the login. Covers session restore, silent re-login after expiry, stories sync, every story album resolving, and play → open album → "Back to story".
- Performance (2026-12-18): album cards refolded the whole library on every redraw and observed the player (redraw every second). "442 Records Later" open: 66% CPU idle, 109% playing (hot phone). Now `AlbumViewModel.storyIndex` (`StoryAlbumIndex`): 0.4% idle, 3.7% playing, 16% scrolling while playing. Measure with `ps -o %cpu` on the simulator's `flo.app/flo` process. Never call `StoryResolver.resolve` from a view body.
- "Back to story" did nothing when the album was opened from the story's "Open album" (a destination link on top of an unchanged path). "Open album" now pushes `LibraryDestination.album`, so the pill pops it.
- One branch: everything (v2 listening log, stay-logged-in, pull-to-refresh fix, labels, all agent slices) was merged into `main` on 2026-12-18. Work on `main` in `/Users/mcasotto/ios_app/flo-stories` (the only checkout), or in a worktree merged back the same day. Architecture, the hard-fork policy and upstream intake: `CLAUDE.md`; ledger: `UPSTREAM.md`.
- IDE "Cannot find type … in scope" errors are SourceKit noise; trust `xcodebuild`.
- Library + labels (2026-12-18, 0.3.0): Library albums sort by last played / recently added (`LibrarySort` in StoriesKit, Navidrome `playDate`/`createdAt`); Library → Labels list (labelgraph `GET /labels`); label About block (labelgraph `label.about`, sweep in `labelgraph/about.py`, owner's texts in labelgraph `notes/*.md`); 44 pt seek bar with tap-to-seek, grab handle closes the player. Review docs: `docs/labels-library.md`, `docs/labels-about.md`. Live tests: `LABELGRAPH_URL=http://127.0.0.1:5225 Tools/live-tests.sh` with `ssh -f -N -L 5225:127.0.0.1:5225 root@192.168.1.10` open (the Mac is off the tailnet). Tests that play write real listens to Navidrome.

## Distribution (same pattern as weightlog; skills in `../.claude/skills/`)

Built and checked locally: `Tools/build-ipa.sh 0.0.1 1` gives a 17.5 MB IPA with the right bundle ID, no Watch app, empty entitlements and no `get-task-allow`. **Not published yet.** The user runs:

```
! gh repo create casotto/flo-stories --public --source /Users/mcasotto/ios_app/flo-stories --remote origin
! git -C /Users/mcasotto/ios_app/flo-stories push -u origin main
! /Users/mcasotto/ios_app/flo-stories/Tools/release.sh 0.1.0
! git -C /Users/mcasotto/ios_app/flo-stories push origin main
```

**Released 0.1.0 on 2026-12-13** (build 620; build numbers count upstream history too). `gh repo set-default casotto/flo-stories` is set: without it `gh` targets the `upstream` remote (kepelet/flo) and release creation fails with a misleading "workflow scope may be required".

Feather source: `https://raw.githubusercontent.com/casotto/flo-stories/main/altstore-source.json` (raw cache lags about 5 minutes). Before the first install, follow `miniapp-sideload`: the bundle ID is distinct from flo, noop and weightlog, and this app does not touch Apple Health.

Constraints (company hooks, do not work around them):
- Claude cannot `git push` to `main`.
- Any command containing `rm -rf` is blocked, even inside a heredoc that writes a script. Stage into `mktemp -d` instead.
- Commit or push only when the user asks; they asked for this commit.
- Other sessions write into `docs/` (e.g. `labels-design.md`). Stage files by name, never `git add -A`.

## Plan

### How to run it: one coordinator, subagents in worktrees

The main session coordinates: it writes each brief, merges branches, runs the simulator check and talks to the user. Implementation goes to subagents with `isolation: "worktree"`, one per slice. Each slice ends as commits on its own branch, together with what it verified.

**Do wave 0 yourself before spawning anyone.** It removes the main source of merge conflicts, which is `project.pbxproj`:

- **W0. `Packages/StoriesKit`**, a local Swift package (iOS 16+) added once to the app target. Move the story model, resolver and fold function into it. All new logic (format parser, offline manifest, listening log store, sync client) goes into the package, which has its own tests (`swift test` runs on macOS in seconds). Agents then add files under `Packages/StoriesKit/Sources/...` and never touch `project.pbxproj`. If an agent must add an app-target file, it registers it with its own ID prefix (agent N uses `570N…`).

### Waves

| Wave | Slice | Agent brief (what, where, done when) | Depends on |
|---|---|---|---|
| 1 | **S2 Offline story** | **Done 2026-12-13.** "Save for offline" on the story reader: enqueue every resolved album through `DownloadViewModel.addItem(album)` after `AlbumViewModel.downloadAlbum` (cover + metadata), plus a per-story progress ring. Add a DEBUG `-FLOForceOffline YES` that makes `NetworkMonitor` report unreachable and stops remote URLs. **Done when** a screenshot shows the story playing an album with ForceOffline on, after saving. Read `.wiki/features/offline-downloads.md` first; downloaded files win over the stream cache in `AlbumService.getStreamUrl`. | W0 |
| 1 | **S4 Listening log** | **Done 2026-12-13.** `ListeningLog` in StoriesKit: append-only events `{songId, albumId, artistId, storyId?, event: start/skip/complete/repeat, position, at}` stored as JSON lines in Application Support. Hooks in `PlayerViewModel`: item change before 30 s or under 50 % played = skip; reaching the end = complete; the same song again within 24 h = repeat. `storyId` comes from a "play context" the reader sets before calling `playItem`. **Done when** unit tests cover the classification and a sim run shows events in the file. Do not change flo's existing scrobble or `HistoryEntity` behaviour. | W0 |
| 1 | **S5a Story format** | **Done 2026-12-13.** Markdown + front matter (`id`, `title`, `dek`, `date`, `links`), with embed lines `::album{artist="…" title="…" location="…" bandcamp="…"}` and `::track{artist="…" album="…" title="…"}` and `[text](story:<id>)` links between stories. Parser in StoriesKit producing the current `Story`/`StoryBlock` model (add `.track`). Convert the built-in story into `stories/best-albums-2026.md` covering **all 17 available albums** with placeholder text. Bundle it as a package resource. **Done when** parser tests pass and the reader renders the bundled file. Write no Bandcamp text into the repo (public); link out. | W0 |
| 1 | **S5b Stories server on tower** | **Done 2026-12-13.** Container `flo-stories` on the tower, house shape (`projects/homelab/apps.md` there). LAN `http://192.168.1.10:3567/stories`, tailnet `https://tower.taild152e4.ts.net:3568/stories`, `GET /healthz`. Canonical source **and stories** live on the tower in `/mnt/user/mattia/dev/projects/flo-stories/` (git); this repo has no server copy. Publishing a story: commit there, then `make push APP=flo-stories` from `projects/homelab` (run inside paseo as uid 99). Report: `/mnt/user/mattia/dev/reports/047-flo-stories-deploy.md`. | none |
| 2 | **S3 Back to story** | **Done 2026-12-13.** Save the reading position for each story (the top-most visible block id, saved on scroll, restored with the existing `ScrollViewReader`). While the play context is a story, show a "Back to story" pill above the mini player that pops to the reader at the saved block, from any tab or depth (`LibraryRouter.homePath`). **Done when** the sim sequence story → play → Open album → artist → pill → reader at the same block has screenshots at each step. | S2, S5a |
| 2 | **S6 Artist offline** | **Done 2026-12-13.** When a story is saved, also cache `getArtist` + `getAlbumsByArtist` for each referenced artist (flo's `LibraryCacheManager`). Offline, the artist page lists all albums and marks the downloaded ones; the others are disabled. **Done when** a ForceOffline screenshot shows the artist page. | S2 |
| 2 | **S7 Sync stories** | **Done 2026-12-13.** The app pulls the index from S5b, caches stories on disk, and offers saving each for offline. The server URL is a setting (Preferences). **Done when** a story edited on the tower appears in the sim without a rebuild. | S5a, S5b |
| 3 | **S8 "What I loved"** | **Done 2026-12-13.** A screen built from the listening log: most repeated, completed and skipped, grouped by story. This is the "think about music I liked" view. | S4 |
| 3 | **Release 0.1.0** | User runs the Distribution commands. Then the phone check: subway test in airplane mode. | S2, S3 |

Wave 1 slices touch different code (S2 the reader and downloads, S4 the player, S5a the package, S5b the server), so they can run in parallel. **S3 must wait for S2 and S5a**, because all three change the reader.

### Rules for every subagent brief

- Give it: the slice text above, this file's "Loops and tools", the files to read first, and what it must not touch (flo's scrobbling, auth, CarPlay, the `upstream` remote).
- It must verify in the simulator with `Tools/sim.sh` and the DEBUG launch args, read its own screenshots, and report what it saw. Code that builds is not done.
- It commits on its branch with the Co-Authored-By trailer and does not push.
- After merging each slice, the coordinator runs `/code-review` on the merge (a fresh read, not the author's) and one simulator check of the whole story flow.
- Add new learnings as dated Lessons in the matching `../.claude/skills/miniapp-*` skill, and commit there.

## Facts worth not rediscovering

- **Tower workspace rules**: anything deployed on the tower follows `/mnt/user/mattia/dev/AGENTS.md`, `README.md` and `projects/homelab/apps.md`: canonical source in `projects/<app>/` (git), scaffold in `projects/homelab/examples/<app>/`, deploy with `docker exec -u 99 -e HOME=/data -w /workspace/projects/homelab paseo make deploy APP=<app>`, port spelled on a phone keypad and recorded in `the_structure.md`, autostart entry, report `reports/NNN-slug.md`. The user asked for this strictly (2026-12-13).

- **Navidrome**: container `navidrome` on the tower (`ssh root@192.168.1.10`), music at `/mnt/user/data/media/music`, scan every minute. Check the library without credentials: `sqlite3 "file:/mnt/user/appdata/navidrome/navidrome.db?mode=ro" "select album_artist,name,song_count from album where …"`.
- **Downloading music**: the `music-download` skill on the tower (`/mnt/user/mattia/dev/.claude/skills/music-download`), run inside the `paseo` container (`docker exec paseo bash -c "cd /workspace/.claude/skills/music-download/scripts && python3 slsk.py health"`). Always pass `--artist`. In a `while read` loop, add `< /dev/null` or it eats the list. It writes straight into the live library, so confirm with the user first.
- **Security**: `slsk.py` has the slskd API key written into the code as a default value. The user was told to rotate it; do not repeat it.
- **flo internals** (`.wiki/` in `../flo` has more): tabs are defined 4–5 times in `ContentView.swift`, so avoid adding a tab (Stories lives on Home). `AlbumViewModel.setActiveAlbum` + `AlbumView` for album pages. `PlayerViewModel.playItem(item:isFromLocal:)` plays a `Playable`. `AlbumService.getSongFromAlbum(id:)` fetches tracks. Navidrome album IDs change when files are re-tagged, so stories reference artist + title, never IDs.

## Open questions for the user

1. Name: keep "Flo Stories", or pick another? (Bundle ID `dev.miniapps.flostories` can stay either way.)
2. Should Stories become its own tab once S3 works? It means touching the 4–5 tab definitions.
3. Who writes stories: only agents (pushing Markdown to the tower folder), or the user too (editing from the phone)?
4. The 3 missing albums: buy on Bandcamp, or retry Soulseek later?
