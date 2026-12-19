# Labels as first-class citizens, plus the Library and player fixes

*2026-12-18, branch `feat/library-sort-labels`. Screens marked **real** come from the `flo-live` simulator against your tower (live UI tests). Screens marked **mock** are static HTML (`docs/mocks/labels-entry-points.html`). Annotate anything: each ★ is my recommendation.*

## 1. What is built and testable now

### 1.1 Seek bar easier to grab (real)

| Before | After |
|---|---|
| Thin bar, 20 pt touch strip; you had to drag, a tap did nothing | 44 pt touch strip (Apple's minimum); a **tap** seeks; while you drag the bar thickens and a thumb shows where you'll land |
| The swipe-down-to-close gesture could steal a drag that started on the bar | The bar's gesture wins over swipe-to-close |
| The grab handle at the top was decoration | The handle is a 44 pt button: tap it to close the player (swipe down still works) |

![Player after a tap at 80 %](screens/labels-library/player-1-after-tap-at-80.png)

### 1.2 Library albums: last played first (real)

The album grid under the Library links now opens on **Last played**, with a menu for **Recently added** and **Name**. The choice is remembered.

- *Last played* is Navidrome's own per-user play date (the date it uses for "Recently played"). Albums you have never played come next, newest uploads first, so a fresh download is easy to find.
- *Recently added* is the date Navidrome first scanned the album.
- Albums changed since the last refresh show up after a pull-to-refresh, as before.

| Last played (default) | Recently added |
|---|---|
| ![](screens/labels-library/library-sort-1-default.png) | ![](screens/labels-library/library-sort-2-recently-added.png) |

The cover-less tile first under *Recently added* is "Single" by The Cheifs. Navidrome marks it `missing` (its files are gone), but the API still lists it. The name sort shows it too. Should missing albums be hidden everywhere?

### 1.3 Library → Labels (real)

A **Labels** link under Artists opens every label with albums in your library: 1,443 labels, most albums first, with search and an A–Z switch. A row opens the label page that already existed (albums by catalog number, artists, related labels).

| Labels list | Label page |
|---|---|
| ![](screens/labels-library/labels-1-list.png) | ![](screens/labels-library/labels-2-label-page.png) |

## 2. Labels compared with Artists and Albums

| Where | Album | Artist | Label today | Gap |
|---|---|---|---|---|
| Library entry | grid | "Artists" link | **"Labels" link (new)** | — |
| Its own page | yes | yes | yes | — |
| Linked from album page | — | artist name | `Warp · WARP21` line | — |
| Linked from artist page | album grid | — | **no** | D2, mock below |
| Now Playing "…" menu | Go to Album | Go to Artist | **no** | D4, mock below |
| Library search | yes | no | **no** | L4, mock below |
| Pin to the top of Library | yes | yes | **no** | L5 |
| Play all / shuffle | yes | yes | **no** | L6 ("Play label", design §7) |
| Offline | downloads | cached for saved stories | **needs the tailnet** | L7 |
| Sort by last played | **yes (new)** | no | no | L2 |

Labels come from `labelgraph` on the tower (tailnet only). Albums and artists come from Navidrome. That is the one structural difference: with Tailscale off, every label surface hides itself or shows "Can't reach the label server".

## 3. Decisions for you

### L1. Labels list layout

| ★ Rows (built) | Cover grid (debug variant `-FLOLabelsLayout grid`) |
|---|---|
| ![](screens/labels-library/labels-1-list.png) | ![](screens/labels-library/labels-3-grid-variant.png) |
| Dense: 6 labels per screen, count on the right, type and artist count under the name. Same pattern as Artists. | Four covers from each label's catalogue. Better for browsing by look, 4 labels per screen. One request per visible tile, so it is slower on a weak connection. |

### L2. Default sort of the Labels list

- ★ **Most albums** (built): the labels that shaped your library come first.
- **A–Z** (built, one tap away).
- **Last played**: labels you've been listening to lately. labelgraph already reads Navidrome's DB, so it can compute this server-side. That needs a small labelgraph change, not an app change.

### D2. Label chips on the artist page (mock)

Accepted on 2026-12-13, not built yet. One row of chips above the albums, derived from the artist's albums, with how many albums sit on each label.

![Artist page with label chips](screens/labels-library/mock-artist.png)

### D4. "Go to Label" in the Now Playing menu (mock)

Same place as Go to Album and Go to Artist. Hidden when the album has no label or the label server is unreachable. The label shown is an example.

![Now Playing menu with Go to Label](screens/labels-library/mock-nowplaying.png)

### L4. Labels in Library search (mock)

A "Labels" group above album results when the search text matches a label name.

![Search with a Labels group](screens/labels-library/mock-search.png)

### L5–L7 (no mock needed)

- **L5 Pin a label**: long-press a label row → Pin, like albums and artists.
- **L6 Play label**: a shuffle button on the label page, weighted toward albums you haven't played (design §7).
- **L7 Offline labels**: cache the label list and visited label pages on the phone, as the artist pages are cached for saved stories.

## 4. How it was checked

- Unit tests: `LibrarySortTests` (orders, Navidrome date formats, fallbacks) and `LabelListTests` (search, sort) in StoriesKit. All 118 StoriesKit tests, 309 `floTests` and 7 offline UI tests pass.
- Live UI tests on `flo-live` (`LABELGRAPH_URL=http://127.0.0.1:5225 Tools/live-tests.sh`, with an SSH tunnel to labelgraph): sort menu round trip, Library → Labels → label page, the grid variant, and seek by tap at 80 % then 25 % plus closing with the handle. The existing live tests still pass.
- The "Last played" order matches Navidrome's `annotation.play_date` (read-only query).
