# Upstream ledger (kepelet/flo)

Flo Stories is a hard fork of [flo](https://github.com/kepelet/flo): we never merge upstream and never send changes back. We take upstream fixes one commit at a time. Each upstream commit gets one row here, recording whether we took it.

- Fork point: upstream `develop` `3922f15` (2026-09-29, "feat(player): crossfade, preload upgrades, and playback diagnostics"). Everything up to it is in `main`.
- `Tools/upstream-intake.sh` lists the upstream commits with no row yet. The process is described under "Upstream intake" in `CLAUDE.md`.
- Decisions: **taken** (cherry-picked as is), **ported** (the idea rewritten for our code), **skipped** (with the reason), **todo** (worth taking, not done yet).

| Upstream | Date | Branch | Subject | Decision | Ours | Why |
|---|---|---|---|---|---|---|
| `cdeb66c` | 2026-12-10 | fix/165-persistent-login | fix(auth): keep users logged in across ND token expiry | **todo** (port part) | | Our `8fd6b0f` already does silent re-login, restores the session offline and prefills the form. Still missing: adopting Navidrome's sliding `X-ND-Authorization` token from 2xx responses (`APIManager.adoptRefreshedTokenIfPresent`), so the session window slides and silent re-logins are rarer. Port only that, with a test. |
| `f98f2e2` | 2026-12-10 | fix/165-persistent-login | test(auth): skip Keychain-backed tests without entitlements, drain 401 notification | **todo** (with `cdeb66c`) | | Its tests cover upstream's auth flow. Take only the ideas that fit our `StayLoggedInTests`. |
| `522c928` | 2026-12-10 | fix/165-persistent-login | ci: retrigger (macOS runner not acquired) | skipped | | An empty commit that only re-ran CI. |
