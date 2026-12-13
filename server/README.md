# Flo Stories server

Read-only, stdlib Python, no database. Serves a folder of `<id>.md` story files.

| Route | Returns |
|---|---|
| `GET /api/ping` | `{"ok": true, "app": "flo-stories"}` |
| `GET /stories` | `[{id, title, dek, date, updatedAt}]`, newest `updatedAt` first |
| `GET /stories/<id>.md` | raw Markdown, `text/markdown; charset=utf-8` |

- `id` is the file name without `.md`, a lower-case slug (`[a-z0-9-]`, max 80, no leading or trailing `-`). Anything else is a 404 before the file system is touched.
- `updatedAt` is the file **mtime** (ISO 8601 UTC, ms), not the front matter `date`. `date` (when the story was written) and `dek` are passed through as strings, `null` if missing. A `git pull` on the tower bumps the mtime of every changed file.
- Every 200 has an `ETag` and `Cache-Control: no-cache`; stories also have `Last-Modified`. Send `If-None-Match` (or `If-Modified-Since`) and get a 304 when nothing changed.
- Every method other than GET gets 405 (HEAD gets the stdlib 501).

Env: `FS_PORT` (8540), `FS_LAN_PORT` (0 = off), `FS_BIND` (127.0.0.1), `FS_STORIES_DIR` (`stories`), `FS_HOSTS` (Host allowlist, empty = any).

```bash
python3 server/test_server.py                       # tests
FS_STORIES_DIR=/path/to/stories python3 server/server.py   # local run on :8540
```

## Tower

| | |
|---|---|
| Container | `flo-stories`, stock `python:3.12-slim`, shared `init.sh` |
| 8540 | container port, published on host `127.0.0.1` only |
| 8541 | `tailscale serve --https=8541` → `127.0.0.1:8540` (tailnet) |
| 8542 | read-only LAN port on `192.168.1.10` |
| Files | `/mnt/user/appdata/flo-stories/{src,stories,init.sh}`; `src` and `stories` mounted read-only |

The stories folder is its own git repo on the tower. Edit and commit there (or push into it); the container only reads.

### First deploy (run from the Mac, in the repo root)

```bash
# 1. folders, shared init.sh, stories git repo
ssh root@192.168.1.10 'set -e
  mkdir -p /mnt/user/appdata/flo-stories/src /mnt/user/appdata/flo-stories/stories
  cp -n /mnt/user/appdata/health-ingest/init.sh /mnt/user/appdata/flo-stories/init.sh
  cd /mnt/user/appdata/flo-stories/stories
  [ -d .git ] || git init -q'

# 2. code + template
rsync -a --delete --exclude __pycache__ --exclude test_server.py --exclude README.md \
  server/ root@192.168.1.10:/mnt/user/appdata/flo-stories/src/
scp server/my-flo-stories.xml root@192.168.1.10:/boot/config/plugins/dockerMan/templates-user/

# 3. seed stories: the bundled story from the app package (after S5a is merged)
scp "$(git ls-files '*best-albums-2026.md' | head -1)" \
  root@192.168.1.10:/mnt/user/appdata/flo-stories/stories/
ssh root@192.168.1.10 'cd /mnt/user/appdata/flo-stories/stories && git add -- *.md &&
  git -c user.name=tower -c user.email=tower@localhost commit -qm "Seed stories" && git log --oneline | head -3'

# 4. container (same flags as the template)
ssh root@192.168.1.10 'docker run -d --name flo-stories --restart unless-stopped \
  --memory=64m --init --entrypoint /init.sh \
  -p 127.0.0.1:8540:8540 -p 192.168.1.10:8542:8542 \
  -e APP_MODE=web -e FS_PORT=8540 -e FS_LAN_PORT=8542 -e FS_BIND=0.0.0.0 \
  -e FS_STORIES_DIR=/stories -e TZ=America/Los_Angeles \
  -e FS_HOSTS=tower.taild152e4.ts.net:8541,tower.taild152e4.ts.net,127.0.0.1:8540,192.168.1.10:8542 \
  -v /mnt/user/appdata/flo-stories/src:/app:ro \
  -v /mnt/user/appdata/flo-stories/stories:/stories:ro \
  -v /mnt/user/appdata/flo-stories/init.sh:/init.sh:ro \
  -l net.unraid.docker.managed=dockerman \
  -l net.unraid.docker.webui=https://tower.taild152e4.ts.net:8541/stories \
  python:3.12-slim && sleep 8 && docker logs flo-stories | tail -5'

# 5. tailnet entry
ssh root@192.168.1.10 'tailscale serve --bg --https=8541 http://127.0.0.1:8540'
```

### Verify (after every deploy)

```bash
ssh root@192.168.1.10 'R="--resolve tower.taild152e4.ts.net:8541:100.73.228.120"
  curl -s $R https://tower.taild152e4.ts.net:8541/api/ping; echo
  curl -s $R https://tower.taild152e4.ts.net:8541/stories; echo
  curl -s -o /dev/null -w "%{http_code} %{content_type}\n" $R https://tower.taild152e4.ts.net:8541/stories/best-albums-2026.md
  curl -s -o /dev/null -w "%{http_code}\n" $R --path-as-is https://tower.taild152e4.ts.net:8541/stories/../init.sh   # 404
  curl -s -o /dev/null -w "%{http_code}\n" -X POST $R https://tower.taild152e4.ts.net:8541/stories                    # 405'
curl -s http://192.168.1.10:8542/stories; echo                                  # LAN read port: index
curl -s -o /dev/null -w "%{http_code}\n" --max-time 3 http://192.168.1.10:8540/  # 000: main port closed on LAN
```

### Later changes

```bash
# code only
rsync -a --delete --exclude __pycache__ --exclude test_server.py --exclude README.md \
  server/ root@192.168.1.10:/mnt/user/appdata/flo-stories/src/
ssh root@192.168.1.10 'docker restart flo-stories'
# stories: no restart, the index is read from disk on every request
ssh root@192.168.1.10 'cd /mnt/user/appdata/flo-stories/stories && git status --short'
```

Undo: `ssh root@192.168.1.10 'tailscale serve --https=8541 off; docker rm -f flo-stories'`.
