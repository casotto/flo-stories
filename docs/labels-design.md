# Record labels as a first-class dimension in flo-stories

*Design discussion, 2026-12-12. No code yet. Annotate each proposal; the ★ option is my recommendation.*

"Label" in this doc always means **record label**: the company that released the album (Warp, 4AD, Blue Note), as on Discogs. It never means a user-made tag.

## 1. What you have today (measured, read-only on the Navidrome DB)

| | count |
|---|---|
| Albums in library | 4,398 |
| Albums with a `recordlabel` tag | 3,360 (76%) |
| Albums with a MusicBrainz release ID | 3,461 (79%) |
| Distinct label strings | 1,479 |

The strings are noisy: `!K7`, `4AD`, `20th Century Records`, and junk like `! Selur Sreleets Hgrubsttip`. The same label also appears under several spellings (`Warp` / `Warp Records` / `Warp Records Ltd.`). **The hard part is getting a clean label identity. The UI is the easier part.**

One correction to the premise: the **ListenBrainz** dump holds listens, popularity and similar-artist data. Label metadata lives in **MusicBrainz**: label entities, aliases, parent/imprint relations, and release → label + catalog number. You don't need to download either full dump to start. 3,461 albums already carry an MBID, so a 1 req/s MusicBrainz API pass takes about an hour and gives exact matches with no fuzzy logic. MusicBrainz also links most labels to their **Discogs** label ID, so the Discogs crosswalk comes free.

## 2. Apps that already have this archetype

| App | What labels are there | Worth stealing |
|---|---|---|
| **Discogs** | Full entity: profile, parent label, sublabels, catalog list (`WARP123`), releases you don't own | Catalog numbers as the sort key; parent/sublabel tree |
| **MusicBrainz** | Label entity with typed relations (imprint of, owned by, distributed by) | Separates "label" from "distributor"; aliases |
| **Bandcamp** | A label is an account with a roster and a discography | Roster-first label page; "label as curator" |
| **Roon** | Every credit is a link; label is one more browsable facet | The **"everything is a link"** navigation model |
| **Apple Music** | Curated pages for big labels only; elsewhere only a ℗ line | Label as a small line in the album header, never a big chrome element |
| **Navidrome web UI** (0.55+) | `recordlabel` as a filter | Already parsed server-side; OpenSubsonic exposes `recordLabels` on albums |

The common archetype is a **faceted entity graph**. Artist, album, label, genre and year are nodes with typed edges, and every page is a hub listing its neighbours. Roon is the purest example, and Discogs is the deepest for labels.

## 3. Proposal A: where label data comes from

- **A1 ★ MusicBrainz enrichment keyed on album MBID.** Exact for the 79% with MBIDs. For the rest, fall back to the normalized tag string.
- **A2 Tags only.** Use Navidrome's `recordLabels` as-is and normalize strings in the app (lowercase, strip "Records/Ltd/Recordings"). Zero infrastructure, but aliases and junk stay.
- **A3 Discogs dump.** Richest label profiles and catalogs, but ~10 GB of monthly XML and string matching for anything without a Discogs ID. Use it later, through the MB → Discogs links, for label profiles only.

## 4. Proposal B: where the logic lives (decluttering)

The rule I'd hold to: **the app never does label reasoning.** It renders entities and edges that something else computed.

- **B1 ★ A small `labelgraph` sidecar on tower**, same pattern as weightlog: tailnet-only container, reads Navidrome's DB read-only, calls MusicBrainz, stores `label`, `label_alias`, `label_relation`, `album_label(album_id, label_id, catno)`, `label_similarity`. It serves a few JSON endpoints: `GET /label/:id`, `GET /album/:id/labels`, `GET /labels?sort=owned`, `GET /label/:id/similar`. The app's change is one client plus one page.
- **B2 Write back into tags** with beets/Picard: clean `LABEL`/`CATALOGNUMBER` tags, Navidrome rescans, and the app only uses OpenSubsonic. It's cleanest in theory, but it rewrites your files and loses relations (parent/imprint) and similarity.
- **B3 In-app.** Build the graph on device from a full `getAlbumList2` sync. That's possible, but it is exactly the clutter you want to avoid.

## 5. Proposal C: navigation between entities

This is the real UX question. The approach is **one route type, one page template, many providers**.

```swift
enum Route: Hashable { case artist(ID), album(ID), label(ID), genre(String), year(Int) }
// One NavigationStack(path:) per tab, one .navigationDestination(for: Route.self)
// EntityPage = Header + [Section]; each Section comes from an edge provider
```

Adding labels then means adding one `Route` case and one provider. You don't write new screens, and existing views keep no per-entity special cases.

Stack depth is the risk ("artist → album → label → artist → album …"). Options:

- **C1 ★ Push always, plus a trail.** Each entity page shows a thin trail of the last 3 hops at the top (`Aphex Twin › Selected Ambient Works › Warp`). Tapping a crumb pops back to it. Long-press on Back already lists the history natively.
- **C2 Pivot instead of push for same-type hops.** Label → sibling label *replaces* the top page instead of stacking. This keeps the stack short, but Back becomes less predictable.
- **C3 Modal entity sheets.** Label opens as a sheet over the album. It's shallow, but you can't chain hops, so it loses the Discogs-style rabbit hole.

## 6. Proposal D: entry points, kept small

- **D1 ★ Album header line:** `Warp · WARP21 · 1992` with the label as a tappable link. That's one line and no new chrome.
- **D2 ★ Artist page:** a "Labels" row of chips (derived: the labels across this artist's albums).
- **D3 Library tab:** add "Labels" next to Artists/Albums, sorted by owned-album count, with search.
- **D4 Now Playing:** the label in the overflow menu only, not on the main player.

## 7. Proposal E: the label page

Sections, in this order, each hidden when empty:

1. **Header:** name, logo (Discogs/Wikidata image if available), years active, parent label link
2. **Play:** "Play label" (shuffle across owned albums, weighted toward unplayed or least-played) and "Label radio"
3. **In your library:** albums sorted by **catalog number** (the Discogs habit, since it reads as the label's own timeline), with a toggle for year
4. **Roster:** artists with owned-album count
5. **Missing from your library:** label releases from MusicBrainz you don't own, each with a "fetch" action that goes through the existing soulseek `music-download` skill, with confirmation, because it writes to the live library
6. **Sublabels / imprints**
7. **Similar labels**

## 8. Proposal F: "similar labels" and "listen like ListenBrainz"

- **F1 ★ Shared-artist overlap.** Jaccard on the artist sets of two labels, computed in the sidecar from MB data (your library plus full label discographies). It's cheap, explainable ("shares 6 artists") and needs no listens.
- **F2 ListenBrainz similar-artists aggregated per label.** Label X is similar to label Y if their rosters are similar. It's richer, but needs the LB similarity dataset, so do it after F1.
- **F3 Your own listens.** Labels you play a lot together. Your scrobbles already go somewhere, so this is a personal "label affinity", good later for a "labels you love" home rail.

## 9. Decisions (review of 2026-12-13)

All ★ recommendations are accepted: A1, B1, C1, D1 + D2, F1 first.

1. **"Missing from your library" is shown** on the label page.
2. **A multi-label release appears under every label** it lists.
3. **Distributors are hidden** by default.
4. **Self-released / "Not On Label" is dropped.** Such an album gets no label.
5. **Scope: only albums with a MusicBrainz release ID get labels** (2026-12-13). This replaces A1's tag-string fallback. Albums without an MBID get no label; Picard tagging for them was considered and left out.

## 10. Suggested order if you go ahead

1. Sidecar ingest: MBIDs → MB labels + catno, alias collapse. Then inspect the label list for junk.
2. App: `Route.label`, the album header line, and a label page with sections 1–4.
3. Library "Labels" tab and artist label chips.
4. Missing discography, then similar labels (F1), then LB similarity.
