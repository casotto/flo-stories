# Label "About": text under the subtitle, expandable

*2026-12-18, branch `feat/library-sort-labels`. All screens are **real**: the `flo-live` simulator, your library, the real label pages. The About text is real text fetched today from MusicBrainz, Wikipedia and Bandcamp. For this preview the app reads it from `docs/mocks/label-about-fixture.json`; labelgraph does not serve it yet (§3). Annotate anything.*

## 1. How it looks

Collapsed: the first paragraph, three lines, then **More**. Expanded: every paragraph, then the source ("From Wikipedia", which opens the page), then a second text from another source if there is one, then link chips. **Less** folds it back. With no text for a label, nothing shows and the page looks like today.

### SST Records: a long Wikipedia intro

| Collapsed | Expanded |
|---|---|
| ![](screens/labels-about/about-sst-1-collapsed.png) | ![](screens/labels-about/about-sst-2-expanded.png) |

### Rhino: a short Wikipedia lead plus MusicBrainz notes

| Collapsed | Expanded | Expanded, scrolled |
|---|---|---|
| ![](screens/labels-about/about-rhino-1-collapsed.png) | ![](screens/labels-about/about-rhino-2-expanded.png) | ![](screens/labels-about/about-rhino-3-expanded-scrolled.png) |

### Feel It Records: almost nothing anywhere

No Wikipedia page and no MusicBrainz annotation. The only text is the Bandcamp bio. It still links out to Bandcamp and Discogs.

| Collapsed | Expanded |
|---|---|
| ![](screens/labels-about/about-feelit-1-collapsed.png) | ![](screens/labels-about/about-feelit-2-expanded.png) |

## 2. Where the text comes from (checked on these three)

| Source | SST | Rhino | Feel It | Notes |
|---|---|---|---|---|
| Discogs profile | — | — | — | **The Discogs API now refuses label lookups without a token.** A personal Discogs token, put on the tower by you, would unlock it (25 → 60 requests/min). Discogs profiles exist for small labels more often than Wikipedia pages do. |
| MusicBrainz annotation | none | long, useful | none | Free, already the source of labelgraph's IDs. Wiki markup, cleaned up on the server. |
| Wikipedia intro (via the MusicBrainz → Wikidata link) | 258 words | 35 words | no page | Free; CC BY-SA, so the "From Wikipedia" link must stay. |
| Bandcamp bio (via the MusicBrainz link) | — | — | 1 line + city | The best source for small DIY labels, but it means reading Bandcamp's HTML, which can break. |

**Proposed order** ★: your own text (below) → Wikipedia intro → Discogs profile (if you add a token) → Bandcamp bio. The MusicBrainz annotation is shown as the second "notes" text when there is one.

## 3. The server side (built 2026-12-18, labelgraph `c4b073d`)

**Status:** deployed. `GET /labels/{id}` sends `label.about`; the sweep runs after every ingest and by hand (`python -m labelgraph.about`, see labelgraph's README). Built as planned below, plus these changes after an independent review and a dry run on 33 real labels (15 got text, 11 of them from Wikipedia):

- A label whose fetch failed (network, 5xx) gets no row, so the next run retries it. One malformed link no longer stops the sweep.
- The Bandcamp fetch only goes to `*.bandcamp.com` over https and refuses redirects elsewhere; bodies are capped at 2 MB.
- A MusicBrainz annotation is the main text only from 40 words up; shorter ones were editor notes ("See details for parent label Telstar.").
- `/healthz` shows `last_about` (sweep progress) next to `last_ingest`, and `label_about` (labels with text).

The original plan:

Same pattern as the stories: the tower fetches and caches, and the phone only talks to our own server.

- **labelgraph gets an `about` step** after the label ingest. For each label with albums in your library (1,443): MusicBrainz URL links + annotation, then Wikidata → Wikipedia intro, then Bandcamp. Polite rate (1 request/s): about 1–2 hours the first time. The results go into a new `label_about` table, refetched every 30 days.
- **`GET /labels/{id}` adds `about`** (text, source, source URL, notes, links). The app change is already on this branch: the field is optional, so the app works with today's server and with the new one.
- **Your own text** ("a space to put text"): Markdown files in the labelgraph project on the tower, one per label (`notes/<label-name>.md`), published like a story (commit + `make push`). Your text replaces the fetched one, and the fetched text stays under "More". Editing from the phone is a later step.
- **Offline**: the label page with its About text is cached on the phone after the first visit. That is the L7 item in `labels-library.md`.

## 4. Decisions

1. Look: three lines collapsed, then More. Is that OK, or should collapsed show more (5 lines) or less (1 line)?
2. Source order (§2), and whether you want to add a Discogs token on the tower.
3. Your own text: Markdown files on the tower (★), or editing in the app from day one?
4. Link chips: Website, Bandcamp, Discogs, Wikidata. Keep, trim or add (Wikipedia, Instagram)?
