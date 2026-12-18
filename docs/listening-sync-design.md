# Detailed listening log → tower → "what I replayed"

*Action plan, 2026-12-13. No code yet. ★ marks my recommendation for each choice.*

**Goal:** every second you hear in Flo Stories, plus every seek, pause and skip, reaches the tower. There an analysis picks out (a) the **songs** you replayed and (b) the **passages inside songs** you went back to hear again, and turns them into something you can use: a playlist, a story, a "Replayed" screen.

## 1. What exists today

| Piece | State |
|---|---|
| App log | `Application Support/ListeningLog/listening.jsonl` on the phone, append-only. Events: `start`, `repeat`, `skip`, `complete`, with `position`, `played`, `duration`, song/album/artist ids + names, `storyId`. Written by `ListeningTracker` (`Packages/StoriesKit/Sources/StoriesKit/ListeningLog.swift`), fed from `PlayerViewModel` (ticks ~1 s, `seek(to:)`, `finish`). |
| What it misses | **Which seconds** were heard (only a total `played`). Seeks are used internally, then thrown away, so a jump back to replay a passage leaves no trace. No pauses, no event id, no play id, no device or route, no story paragraph. A play that's left after ≥ 50 % but before the end gets no closing event. |
| Tower | Nothing receives it. `flo-stories` (3567/3568) is GET-only by design and mounts its folders `:ro`. |
| Navidrome | Already has a `scrobbles` table: **964 song-level plays** since 2025-12-22 (one row per scrobble: song id + time). This gives a whole-song history but no seconds. Useful as a backfill and as a cross-check. |

## 2. Data model (v2 log)

Replace "one event per play phase" with three record types. All are append-only, each with a device-made UUID, so syncing them is idempotent (`INSERT OR IGNORE`) and never needs last-write-wins.

```jsonc
// play: opened when a song starts, closed when it's left
{"t":"play","id":"P-UUID","songId":"…","title":"…","artist":"…","album":"…","albumId":"…","artistId":"…",
 "duration":312.4,"startedAt":"2026-12-14T08:12:03.120Z","endedAt":"…","end":"next|prev|end|pick|stop|kill",
 "storyId":"best-albums-2026","storyBlock":"inferno","source":"story|album|queue|shuffle|search",
 "offline":true,"route":"headphones|speaker|car|airplay","device":"iPhone","app":"0.3.0","v":2}

// segment: one contiguous stretch actually heard, inside a play
{"t":"seg","id":"S-UUID","play":"P-UUID","from":61.0,"to":118.5,"at":"…","why":"seek|pause|end|leave"}

// seek: every jump, with direction
{"t":"seek","id":"K-UUID","play":"P-UUID","from":118.5,"to":64.0,"at":"…"}   // to < from = went back
```

- A **segment** closes on a seek, a pause, the end of the song or leaving it. The tracker already has the tick loop and the `maxTickStep` seek detection; it just keeps `from` and emits.
- **Pauses** are the gap between one segment's `at` and the next one's start. No extra record type.
- `start/repeat/skip/complete` become **derived** (on the tower and in the app), so the classification rules can change without losing data. The current `ListeningStats` keeps working: it gets a small adapter that derives the old kinds from v2.
- Existing v1 lines stay. The upload marks them `v:1` with a deterministic id (uuid5 of the line), so nothing is lost and nothing is sent twice.

Size check: ~3 records per song. 50 songs a day is about 150 short JSON lines, under 1 MB a year.

## 3. The tower side: a new house-standard app `listenlog`

**Choice:**
- **★ New app `listenlog`**: a write API with pairing, own SQLite. This keeps `flo-stories` GET-only and stateless, which is its security posture.
- Add POST to `flo-stories`: fewer containers, but the read-only content server would then hold state and need write mounts.

Shape (follows `/mnt/user/mattia/dev/AGENTS.md`, `projects/homelab/apps.md`, skill `miniapp-unraid-sync`):

| | |
|---|---|
| Source | `/mnt/user/mattia/dev/projects/listenlog/` (git), scaffold `projects/homelab/examples/listenlog/{app.mk,template.xml}`, `main.py` + `GET /healthz`, tests, report `reports/NNN-listenlog-deploy.md` |
| Ports | **5786 = LSTN** on 127.0.0.1, **https 5787** via `tailscale serve`, read-only LAN export **5788**. All three checked free 2026-12-13. Record them in `the_structure.md`. |
| Auth | weightlog pairing: a one-time 8-char code on the tailnet page (owner-only `Tailscale-User-Login`), turned into a bearer token kept in the phone's Keychain. |
| API | `GET /api/ping` · `POST /api/pair/redeem` · `POST /api/events {records:[…]}` → `{accepted, duplicate, cursor}` (one transaction, field allowlist, size cap) · `GET /api/plays?since=` (bearer) |
| LAN read-only (for agents, like the coach reads weightlog) | `/replays.md`, `/replays.json`, `/plays.json?days=30`. Never write routes on the LAN port. |
| Storage | `plays`, `segments`, `seeks` tables + `songs` (name triplet ↔ current Navidrome id; ids change when files are re-tagged, so analysis keys on artist + album + title) |
| Backfill | `import_scrobbles.py`: dry run by default, `--apply`. Reads `navidrome.db` read-only and writes `plays` rows with `source:"navidrome"` and no segments. |

## 4. The app side: sync

- **Pairing** in Preferences → "Listening sync": shows the tower URL, a "Pair" field for the code, and the status (last upload, records waiting).
- **Upload**: on launch, on foreground, every 20 new records, and when the network comes back. Batches of ≤ 500. The phone keeps an `uploadedThrough` byte offset per log file, advanced only after the server's ack. A lost reply is harmless because ids dedupe.
- **Offline first**: the JSONL file stays the source of truth on the phone. Nothing is deleted after upload, at least in v1. Rotate yearly.
- **Tailnet only** (`https://tower.taild152e4.ts.net:5787`). DEBUG builds use the Mac's local test server, because the Mac isn't on the tailnet.

## 5. Analysis: finding the replayed pieces

Run on the tower: a nightly job in the container, plus an on-demand `python -m listenlog.analyze`.

**Songs replayed**
- Plays per song in a day, a week, all time. Back-to-back repeats (same song again within 10 min) weigh more than coming back days later.
- Completion ratio and skip ratio per song, album and artist; story attribution ("came from *Best Albums 2026*, then replayed 6×").

**Passages replayed** (the new part)
1. Per song, build a **heard-count per second** from all segments (1 s buckets).
2. **Within one play:** a backward `seek` whose target falls inside already-heard seconds means you went back on purpose. The re-heard range `[to, from]` is a candidate passage.
3. **Across plays:** seconds whose heard-count is well above the song's median, e.g. ≥ 2× and ≥ 3 hearings, form "hot" ranges. Merge ranges that are less than 5 s apart, and drop any shorter than 8 s.
4. Score each passage on rewinds, extra hearings and recency. Output `{song, from, to, score, rewinds, hearings, firstAt, lastAt, story?}`.

Outputs:
- `/replays.md` and `/replays.json` on the LAN port: top songs and top passages, with timestamps like `Inferno – BoC, 1:04–1:58, rewound 4×`.
- **Flo Stories "Replayed" screen** (next to "What I loved"): reads `/api/replays`. Tapping a passage plays the song **from `from`**. That's a small player hook: `seek` after `playItem`.
- **Optional: Navidrome playlist "Replayed"**, rebuilt weekly through the Subsonic API. This writes to Navidrome, so it needs your OK first.
- **Optional: a monthly story** "What I replayed in December", written by an agent into `projects/flo-stories/stories/` with `tools/check_story.py`, embedding the albums and quoting the passages.

## 6. Steps (each ends with something verified)

| # | Step | Done when |
|---|---|---|
| 1 | **v2 capture in StoriesKit**: `play/seg/seek` records, v1 adapter for `ListeningStats`, end reasons, story block, route, offline flag. Unit tests with synthetic tick streams (seek back, pause, crossfade, kill). | `swift test` green; a sim run with `-FLOStoryAutoPlay` plus a scripted seek produces the expected lines |
| 2 | **`listenlog` server** (house shape), pairing copied from weightlog, `POST /api/events` with dedupe, tests | local tests green; deployed from paseo; the skill's verify block passes (ping 200, LAN main port closed) |
| 3 | **Backfill** from Navidrome `scrobbles` | dry run shows ~964 plays; `--apply`; re-running inserts 0 |
| 4 | **App sync + pairing UI** | sim → local server e2e script: records arrive once, survive a killed reply, upload resumes after offline |
| 5 | **Analyzer** + `/replays.md` | fixture tests for rewind detection and hot ranges; a real report from the backfill plus a week of v2 data |
| 6 | **"Replayed" screen** in the app, play-from-passage | screenshot of the screen; tapping a passage starts at `from` |
| 7 | Release 0.3.0, phone pairing (you), one week of listening, then review the report together and tune the thresholds | first real passages listed |
| opt | Navidrome "Replayed" playlist; monthly story | after your OK (writes to Navidrome / publishes a story) |

Steps 1 and 2 are independent and can run in parallel, as subagents in worktrees, following the HANDOFF plan rules. Step 4 needs both. Step 3 needs step 2. Step 5 can start on step 3's data.

## 7. Decisions (user, 2026-12-14)

1. New `listenlog` app on the tower.
2. Passages from rewinds **and** repeated hearings.
3. The phone keeps its full log after upload (offline stats, no loss if the tower is down).
4. The Navidrome "Replayed" playlist and the monthly story are **part of v1**. Approved: the weekly playlist rebuild writes to Navidrome.
5. Agents may read everything on the LAN read-only port. "I want the systems in sync and unraid has access to everything": story reading positions and saved-story state go to the tower too (record type `read`), not only listening.

Privacy: this is your own listening data. It stays on the tailnet and the LAN read-only port, and is never committed to `casotto/flo-stories` (public) or to the tower project's git.
