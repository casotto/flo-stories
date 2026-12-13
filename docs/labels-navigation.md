# How you move around record labels in flo-stories

*Explainer, 2026-12-13. Branch `labels` (commit 86c91f5). What is built is marked **built**; the rest is planned. Annotate anything you want changed.*

## 1. The idea in one picture

Every screen is one *thing*: an album, an artist or a label. Each screen links to the things next to it. You move by tapping a link, and you go back with Back. There are no new tabs and no menus.

```
            ┌──────────── artist page ◄─────────────┐
            │  (Labels chips: planned)              │ roster row
            ▼                                       │
        album page ── "Warp · WARP21" ──► label page ─┤
            ▲             (built)            │       │ related labels
            │                                │       ▼
            └────── album tile (built) ◄─────┘   other label page
```

- **Album → label:** the line under genre and year. **Built.**
- **Label → album:** every tile in "In your library". **Built.**
- **Label → artist:** every row in "Artists". **Built.** It links only when the artist is in your library list; otherwise the row is plain text.
- **Label → label:** every row in "Related labels" (imprints, parents). **Built.**
- **Artist → label:** a row of label chips on the artist page. **Planned** (design D2).
- **Library → labels:** a "Labels" list next to Artists and Albums, sorted by how many albums you own. **Planned** (design D3).

## 2. Where you start: the album screen (built)

![Album with its label line](screens/labels-mock-album.png)

One line under genre and year: **label · catalog number**, in the accent colour, so it reads as a link like the artist name above it.

- A co-release shows both labels: `Warp · WARP21 / Nothing · NO-11`.
- Hidden labels (distributors) never show.
- No label (album without a MusicBrainz ID, or self-released): the line disappears. There is no "Unknown label" text.
- Labelgraph unreachable (Tailscale off): the line also disappears. The album still works; labels are extra.

## 3. The label page (built)

![Label page](screens/labels-mock-page.png)

**On your compilations** (collapsed, under the album grid): tracks of this label that sit only in a compilation folder named after something else (for example `Compilations/The Biggest Prize in Sport/`). Navidrome lists each one as an album, but you own one or a few tracks, and the cover is the compilation's. They appear as rows without covers, and they don't count toward the album total or the Artists list. Real data, Kill Rock Stars:

![Loose tracks section](screens/labels-real-loose.png)

Top to bottom:

1. **Name** as the large title, and one subtitle line: type · country · years (`Original Production · GB · since 1989`).
2. **In your library**: album tiles sorted by **catalog number**, so the grid reads like the label's own timeline (WARP6, WARP21, WARP55…). The catalog number sits under each tile.
3. **Artists**: one row per artist with how many of their albums you own on this label.
4. **Related labels**: imprints, parent labels, renames, from MusicBrainz.

Not there yet (design §7, later steps): **Play label** (shuffle across its albums), **Missing from your library** (with a fetch button that asks first), **Similar labels**.

## 4. Going deep and coming back

You can chain hops for as long as you like: album → Warp → Boards of Canada → another album → its label → …

What keeps you from getting lost, today:

- **Back** returns one step at a time, with the usual swipe from the left edge.
- **Long-press Back** lists every screen in the chain, so you can jump straight to any of them. iOS does this on its own.
- Each tab keeps its own chain. Switching tabs and coming back puts you where you were.

Planned (design C1): a thin **trail** under the title showing the last three hops, `Music Has the Right… › Warp › Boards of Canada`. Tapping a crumb jumps back to it. Long-press Back already does the same job, so the trail is optional.

## 5. What it looks like when things are missing

| Situation | Album screen | Label page |
|---|---|---|
| Album has a label | `Warp · WARP21` link | normal |
| No MusicBrainz ID / self-released | no line | — |
| Only a distributor | no line | — |
| Tailscale off | no line | "Can't reach the label server. It's on the tailnet: check Tailscale is on." |
| Related label with none of your albums | — | "None of this label's albums are in your library." |

## 6. Choices you may want to change

- **Line position:** under genre/year (now), or merged into it: `Electronic • 1998 • Warp`.
- **Catalog number:** shown on the album line and under tiles (now), or only on the label page.
- **Tile sort:** catalog number (now) or year. A toggle is possible.
- **Artists without a page:** shown as plain text (now) or hidden.
- **Trail:** build it, or rely on long-press Back.
- **Next entry point to build:** artist label chips (D2) or a Library "Labels" list (D3).
