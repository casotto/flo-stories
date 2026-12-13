"""End-to-end tests against a real server on a random port. Run: python3 test_server.py"""

import http.client
import json
import os
import tempfile
import threading
import unittest
from http.server import ThreadingHTTPServer

import server

STORY_A = """---
id: first-story
title: "The first story"
dek: A short dek: with a colon
date: 2026-12-01
links:
  - title: Somewhere
    url: https://example.com
---

Placeholder text.

::album{artist="Some Artist" title="Some Album"}
"""

STORY_B = """---
id: second
title: Second
---
Body without dek or date.
"""

NO_FRONT_MATTER = "Just text, no front matter.\n"


class ServerTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.mkdtemp()
        cls.root = os.path.join(cls.tmp, "stories")
        os.mkdir(cls.root)
        cls.write("first-story.md", STORY_A, mtime=1_765_000_000)
        cls.write("second.md", STORY_B, mtime=1_766_000_000)
        cls.write("plain.md", NO_FRONT_MATTER, mtime=1_764_000_000)
        cls.write("Not-Valid.md", STORY_B)      # upper case: not a valid id, never listed
        cls.write("notes.txt", "not a story")   # not .md
        with open(os.path.join(cls.tmp, "secret.md"), "w") as f:
            f.write("outside the folder")
        os.symlink(os.path.join(cls.tmp, "secret.md"), os.path.join(cls.root, "escape.md"))
        server.Handler.stories_dir = cls.root
        cls.httpd = ThreadingHTTPServer(("127.0.0.1", 0), server.Handler)
        cls.port = cls.httpd.server_address[1]
        threading.Thread(target=cls.httpd.serve_forever, daemon=True).start()

    @classmethod
    def tearDownClass(cls):
        cls.httpd.shutdown()

    @classmethod
    def write(cls, name, text, mtime=None):
        path = os.path.join(cls.root, name)
        with open(path, "w", encoding="utf-8") as f:
            f.write(text)
        if mtime:
            os.utime(path, (mtime, mtime))

    def call(self, method, path, headers=None):
        # http.client sends the path as given, so traversal attempts reach the server unnormalized.
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        conn.request(method, path, headers=headers or {})
        r = conn.getresponse()
        body = r.read()
        conn.close()
        return r.status, dict(r.getheaders()), body

    # -- index
    def test_index(self):
        status, h, body = self.call("GET", "/stories")
        self.assertEqual(status, 200)
        self.assertEqual(h["Content-Type"], "application/json; charset=utf-8")
        items = json.loads(body)
        self.assertEqual([s["id"] for s in items], ["second", "first-story", "plain"])  # newest mtime first
        first = items[1]
        self.assertEqual(first["title"], "The first story")
        self.assertEqual(first["dek"], "A short dek: with a colon")
        self.assertEqual(first["date"], "2026-12-01")
        self.assertEqual(first["updatedAt"], "2025-12-06T05:46:40.000Z")
        self.assertEqual(items[0]["dek"], None)
        self.assertEqual(items[2]["title"], "plain")  # no front matter: title falls back to id
        self.assertNotIn("links", first)

    def test_index_cache(self):
        _, h, _ = self.call("GET", "/stories")
        self.assertEqual(h["Cache-Control"], "no-cache")
        status, h2, body = self.call("GET", "/stories", {"If-None-Match": h["ETag"]})
        self.assertEqual((status, body), (304, b""))
        self.assertEqual(h2["ETag"], h["ETag"])
        self.assertEqual(self.call("GET", "/stories", {"If-None-Match": '"stale"'})[0], 200)

    def test_index_changes_when_a_story_changes(self):
        _, h, _ = self.call("GET", "/stories")
        self.write("third.md", "---\ntitle: Third\n---\n", mtime=1_767_000_000)
        try:
            status, h2, body = self.call("GET", "/stories", {"If-None-Match": h["ETag"]})
            self.assertEqual(status, 200)
            self.assertEqual(json.loads(body)[0]["id"], "third")
            self.assertNotEqual(h2["ETag"], h["ETag"])
        finally:
            os.remove(os.path.join(self.root, "third.md"))

    # -- fetch
    def test_fetch(self):
        status, h, body = self.call("GET", "/stories/first-story.md")
        self.assertEqual(status, 200)
        self.assertEqual(h["Content-Type"], "text/markdown; charset=utf-8")
        self.assertEqual(body.decode("utf-8"), STORY_A)
        self.assertEqual(h["Last-Modified"], "Sat, 06 Dec 2025 05:46:40 GMT")
        self.assertTrue(h["ETag"].startswith('"'))

    def test_fetch_cache(self):
        _, h, _ = self.call("GET", "/stories/first-story.md")
        self.assertEqual(self.call("GET", "/stories/first-story.md", {"If-None-Match": h["ETag"]})[0], 304)
        self.assertEqual(self.call("GET", "/stories/first-story.md", {"If-None-Match": f'"x", W/{h["ETag"]}'})[0], 304)
        self.assertEqual(self.call("GET", "/stories/first-story.md", {"If-Modified-Since": h["Last-Modified"]})[0], 304)
        self.assertEqual(self.call("GET", "/stories/first-story.md",
                                   {"If-Modified-Since": "Mon, 01 Dec 2025 00:00:00 GMT"})[0], 200)
        # If-None-Match wins over If-Modified-Since
        self.assertEqual(self.call("GET", "/stories/first-story.md",
                                   {"If-None-Match": '"stale"', "If-Modified-Since": h["Last-Modified"]})[0], 200)
        self.assertEqual(self.call("GET", "/stories/first-story.md", {"If-Modified-Since": "garbage"})[0], 200)

    # -- 404 and traversal
    def test_404(self):
        for path in ["/stories/missing.md", "/stories/first-story", "/stories/first-story.txt",
                     "/stories/Not-Valid.md", "/nope", "/"]:
            with self.subTest(path=path):
                self.assertEqual(self.call("GET", path)[0], 404)

    def test_traversal(self):
        for path in ["/stories/../secret.md", "/stories/..%2Fsecret.md", "/stories/%2e%2e%2fsecret.md",
                     "/stories/../../etc/passwd.md", "/stories/escape.md", "/stories/.md",
                     "/stories//etc/passwd.md", "/stories/first-story.md/../../secret.md",
                     "/stories/-first.md", "/stories/first%00.md", "/stories/" + "a" * 81 + ".md"]:
            with self.subTest(path=path):
                status, _, body = self.call("GET", path)
                self.assertEqual(status, 404)
                self.assertNotIn(b"outside the folder", body)
        ids = [s["id"] for s in json.loads(self.call("GET", "/stories")[2])]
        self.assertNotIn("escape", ids)  # symlink out of the folder is not listed

    def test_story_path_unit(self):
        self.assertIsNotNone(server.story_path(self.root, "first-story"))
        for bad in ["../secret", "..", "", "a/b", "escape", "A", "a.b", "a\\b", "first-story\n"]:
            with self.subTest(bad=bad):
                self.assertIsNone(server.story_path(self.root, bad))

    # -- read-only
    def test_read_only(self):
        for method in ["POST", "PUT", "PATCH", "DELETE", "OPTIONS"]:
            with self.subTest(method=method):
                status, h, _ = self.call(method, "/stories/first-story.md")
                self.assertEqual(status, 405)
                self.assertEqual(h["Allow"], "GET")

    def test_ping(self):
        status, _, body = self.call("GET", "/api/ping")
        self.assertEqual((status, json.loads(body)), (200, {"ok": True, "app": "flo-stories"}))

    def test_host_allowlist(self):
        server.HOSTS = {"tower.example:8541"}
        try:
            self.assertEqual(self.call("GET", "/stories", {"Host": "evil.example"})[0], 421)
            self.assertEqual(self.call("GET", "/stories", {"Host": "tower.example:8541"})[0], 200)
        finally:
            server.HOSTS = set()

    # -- front matter unit
    def test_front_matter(self):
        self.assertEqual(server.front_matter(STORY_B), {"id": "second", "title": "Second"})
        self.assertEqual(server.front_matter("---\ntitle: open\nno closing line\n"), {})
        self.assertEqual(server.front_matter("title: x\n"), {})
        self.assertEqual(server.front_matter("---\r\ntitle: 'CRLF'\r\n---\r\n"), {"title": "CRLF"})
        # Same leniency as the app's StoryParser: BOM and leading blank lines.
        self.assertEqual(server.front_matter("\ufeff---\ntitle: bom\n---\n"), {"title": "bom"})
        self.assertEqual(server.front_matter("\n\n---\ntitle: blank\n---\n"), {"title": "blank"})

    def test_unreadable_folder_is_empty_index(self):
        import tempfile
        with tempfile.NamedTemporaryFile() as f:  # a file, not a directory
            self.assertEqual(server.index(f.name), [])


if __name__ == "__main__":
    unittest.main(verbosity=2)
