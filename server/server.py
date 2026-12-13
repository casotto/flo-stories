"""Flo Stories server. Stdlib only, read-only, no database.

Serves a folder of Markdown stories (on the tower a git-tracked folder, mounted
read-only into the container):

    GET /api/ping            -> {"ok": true, "app": "flo-stories"}
    GET /stories             -> [{id, title, dek, date, updatedAt}], newest updatedAt first
    GET /stories/<id>.md     -> the raw Markdown, text/markdown; charset=utf-8

The id is the file name without `.md` (the front matter `id` should match it; the
file name wins, because that is what the URL addresses). `updatedAt` is the file's
mtime in ISO 8601 UTC with ms, not the front matter `date`: `date` is when the story
was written, while the app needs to know when the file last changed to refresh its
cache. A `git pull` on the tower sets the mtime of every file it changes, so an
edit shows up as a newer `updatedAt`. `date` is passed through as written.

Caching: every 200 carries an ETag (sha256 of the body) and `Cache-Control: no-cache`,
so the app keeps its copy and revalidates with If-None-Match for a cheap 304.
Stories also carry Last-Modified and honour If-Modified-Since.

Trust boundary: the network. The main port is published on the host's 127.0.0.1
only and `tailscale serve` is the one way in from the tailnet. An optional second
port (FS_LAN_PORT) serves the same routes on the home LAN. That is safe because the
whole server is GET-only: it has no writes, no auth state, no secrets and no
headers it trusts, every other method gets 405, and a story id must match a strict
slug pattern before it touches the file system (no `/`, `.` or `%`, so no path
traversal), and the resolved path must still sit inside the stories folder. The
worst a LAN client can do is read the stories, which is what the port is for.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
from datetime import datetime, timezone
from email.utils import format_datetime, parsedate_to_datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(os.environ.get("FS_PORT", "8540"))
BIND = os.environ.get("FS_BIND", "127.0.0.1")
STORIES_DIR = os.environ.get("FS_STORIES_DIR", "stories")
# Comma-separated Host header allowlist (blocks DNS rebinding). Empty = allow any.
HOSTS = {h.strip() for h in os.environ.get("FS_HOSTS", "").split(",") if h.strip()}
# Optional read-only LAN port; 0 = off. Same GET-only handler, see the docstring.
LAN_PORT = int(os.environ.get("FS_LAN_PORT", "0"))

ID_RE = re.compile(r"[a-z0-9](?:[a-z0-9-]{0,78}[a-z0-9])?")  # fullmatch: lower-case slug, max 80
STORY_PATH_RE = re.compile(r"^/stories/([^/]+)\.md$")
MAX_STORY_BYTES = 1 << 20
FRONT_MATTER_KEYS = ("id", "title", "dek", "date")


# ---------- stories ----------

def iso(ts: float) -> str:
    dt = datetime.fromtimestamp(ts, timezone.utc)
    return dt.strftime("%Y-%m-%dT%H:%M:%S.") + f"{dt.microsecond // 1000:03d}Z"


def story_path(root: str, story_id: str) -> str | None:
    """The file for a valid id, or None. Never returns a path outside root."""
    if not ID_RE.fullmatch(story_id):
        return None
    root_real = os.path.realpath(root)
    path = os.path.realpath(os.path.join(root_real, story_id + ".md"))
    if os.path.dirname(path) != root_real or not os.path.isfile(path):
        return None  # a symlink pointing out of the folder lands here too
    return path


def front_matter(text: str) -> dict:
    """Top-level `key: value` pairs between the leading `---` lines.

    Reads only the scalar keys the index needs; nested values (such as `links`)
    are skipped. Quotes around a value are removed.
    """
    # Match the app's parser: ignore a UTF-8 BOM and leading blank lines.
    lines = text.lstrip("\ufeff").splitlines()
    while lines and not lines[0].strip():
        lines.pop(0)
    if not lines or lines[0].strip() != "---":
        return {}
    meta = {}
    for line in lines[1:]:
        if line.strip() == "---":
            return meta
        m = re.match(r"^([A-Za-z_][\w-]*):\s*(.*?)\s*$", line)
        if m and m.group(1) in FRONT_MATTER_KEYS:
            value = m.group(2)
            if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
                value = value[1:-1]
            meta[m.group(1)] = value
    return {}  # no closing `---`: not front matter


def read_story(path: str) -> bytes:
    with open(path, "rb") as f:
        data = f.read(MAX_STORY_BYTES + 1)
    if len(data) > MAX_STORY_BYTES:
        raise ValueError("story too large")
    return data


def index(root: str) -> list[dict]:
    items = []
    try:
        names = sorted(os.listdir(root))
    except OSError:  # missing, unreadable or not a directory (bad mount/chmod)
        return []
    for name in names:
        if not name.endswith(".md"):
            continue
        story_id = name[:-3]
        path = story_path(root, story_id)
        if not path:
            continue
        try:
            meta = front_matter(read_story(path).decode("utf-8"))
            mtime = os.stat(path).st_mtime
        except (OSError, ValueError, UnicodeDecodeError) as exc:
            print(f"skipping {name}: {exc}", flush=True)
            continue
        if meta.get("id") and meta["id"] != story_id:
            print(f"warning: {name} has front matter id {meta['id']!r}; serving it as {story_id!r}", flush=True)
        items.append({
            "id": story_id,
            "title": meta.get("title") or story_id,
            "dek": meta.get("dek") or None,
            "date": meta.get("date") or None,
            "updatedAt": iso(mtime),
        })
    items.sort(key=lambda s: (s["updatedAt"], s["id"]), reverse=True)
    return items


def etag(data: bytes) -> str:
    return '"' + hashlib.sha256(data).hexdigest()[:32] + '"'


# ---------- HTTP ----------

class Handler(BaseHTTPRequestHandler):
    server_version = "flo-stories/1"
    stories_dir = STORIES_DIR

    def log_message(self, fmt, *args):  # never log query strings
        print(f"{self.address_string()} {self.command} {self.path.split('?')[0]} {args[1] if len(args) > 1 else ''}",
              flush=True)

    def send_body(self, status: int, data: bytes, content_type: str, headers: dict | None = None) -> None:
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("X-Content-Type-Options", "nosniff")
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(data)

    def send_json(self, status: int, body, headers: dict | None = None) -> None:
        h = {"Cache-Control": "no-store"} if headers is None else headers
        self.send_body(status, json.dumps(body).encode(), "application/json", h)

    def send_cached(self, data: bytes, content_type: str, mtime: float | None = None) -> None:
        """200 with validators, or 304 if the client's copy is current."""
        tag = etag(data)
        headers = {"ETag": tag, "Cache-Control": "no-cache"}
        if mtime is not None:
            headers["Last-Modified"] = format_datetime(datetime.fromtimestamp(int(mtime), timezone.utc), usegmt=True)
        if self.not_modified(tag, mtime):
            self.send_response(304)
            for k, v in headers.items():
                self.send_header(k, v)
            self.end_headers()
            return
        self.send_body(200, data, content_type, headers)

    def not_modified(self, tag: str, mtime: float | None) -> bool:
        inm = self.headers.get("If-None-Match")
        if inm is not None:  # takes precedence over If-Modified-Since (RFC 9110)
            return inm.strip() == "*" or tag in [t.strip().removeprefix("W/") for t in inm.split(",")]
        ims = self.headers.get("If-Modified-Since")
        if ims and mtime is not None:
            try:
                since = parsedate_to_datetime(ims)
                if since.tzinfo is None:  # "-0000" dates come back naive; HTTP dates are UTC
                    since = since.replace(tzinfo=timezone.utc)
                return int(mtime) <= since.timestamp()
            except (TypeError, ValueError):
                return False
        return False

    def host_ok(self) -> bool:
        if not HOSTS or self.headers.get("Host", "") in HOSTS:
            return True
        self.send_json(421, {"error": "unexpected Host"})
        return False

    def do_GET(self):
        if not self.host_ok():
            return
        path = self.path.split("?")[0]
        if path == "/api/ping":
            return self.send_json(200, {"ok": True, "app": "flo-stories"})
        if path in ("/stories", "/stories/"):
            data = json.dumps(index(self.stories_dir), ensure_ascii=False).encode()
            return self.send_cached(data, "application/json; charset=utf-8")
        m = STORY_PATH_RE.match(path)
        if m:
            file = story_path(self.stories_dir, m.group(1))
            if file:
                try:
                    data = read_story(file)
                    return self.send_cached(data, "text/markdown; charset=utf-8", os.stat(file).st_mtime)
                except (OSError, ValueError):
                    pass
        self.send_json(404, {"error": "not found"})

    # Read-only: refuse every other method, including ones a future version might add.
    def _deny(self):
        self.send_json(405, {"error": "read-only"}, {"Allow": "GET", "Cache-Control": "no-store"})

    do_POST = do_PUT = do_PATCH = do_DELETE = do_OPTIONS = _deny  # HEAD: stdlib 501, no body


def main() -> None:
    if LAN_PORT:
        import threading
        lan = ThreadingHTTPServer((BIND, LAN_PORT), Handler)
        threading.Thread(target=lan.serve_forever, daemon=True).start()
        print(f"flo-stories read-only LAN port on {BIND}:{LAN_PORT}", flush=True)
    httpd = ThreadingHTTPServer((BIND, PORT), Handler)
    print(f"flo-stories listening on {BIND}:{PORT}, stories in {os.path.realpath(STORIES_DIR)}", flush=True)
    httpd.serve_forever()


if __name__ == "__main__":
    main()
