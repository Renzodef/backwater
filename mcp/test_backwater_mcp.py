"""Run with: python3 -m unittest discover mcp"""
import io
import json
import os
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).parent))
import backwater_mcp as mcp  # noqa: E402

PASSWORD = "open sesame"


class FakeNavidrome(ThreadingHTTPServer):
    """One artist, two albums with three songs each, and playlists that can be changed."""

    daemon_threads = True

    def __init__(self):
        super().__init__(("127.0.0.1", 0), FakeHandler)
        self.playlists = {"p0": {"id": "p0", "name": "Slow evening", "owner": "listener", "entry": self.songs(["a11"])}}
        self.keeps_bookmarks = True
        self.bookmarks = {"a11": {"entry": {"id": "a11"}, "position": 5000, "comment": "My place"}}
        self.stars, self.asked, self.queue, self.moved_to, self.refused, self.down = [], [], None, None, (), False
        threading.Thread(target=self.serve_forever, args=(0.01,), daemon=True).start()

    url = property(lambda self: f"http://127.0.0.1:{self.server_port}")

    @staticmethod
    def songs(identifiers):
        return [{"id": each, "title": f"Song {each}", "artist": "The Tides", "album": f"Album {each[:2]}", "duration": 125} for each in identifiers]

    def count(self, endpoint):
        return sum(1 for name, _ in self.asked if name == endpoint)


class FakeHandler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        parts = urllib.parse.urlsplit(self.path)
        endpoint = parts.path.rsplit("/", 1)[-1]
        query = urllib.parse.parse_qs(parts.query)
        self.server.asked.append((endpoint, query))
        if self.server.down:
            return self.connection.close()
        if self.server.moved_to:
            self.send_response(302)
            self.send_header("Location", self.server.moved_to + self.path)
            self.end_headers()
            return
        body = self.answer(endpoint, query)
        data = json.dumps({"subsonic-response": {"status": "ok", "version": "1.16.1", **body}}).encode()
        self.send_response(200)
        self.end_headers()
        self.wfile.write(data)

    def answer(self, endpoint, query):
        server, first = self.server, lambda name: query.get(name, [""])[0]
        if first("t") != mcp.hashlib.md5((PASSWORD + first("s")).encode()).hexdigest():
            return {"status": "failed", "error": {"code": 40, "message": "Wrong username or password"}}
        if endpoint in server.refused:
            return {"status": "failed", "error": {"code": 50, "message": "not permitted"}}
        identifier = first("id")
        missing = {"status": "failed", "error": {"code": 70, "message": "not found"}}
        albums = [{"id": each, "name": f"Album {each}", "artist": "The Tides", "year": 1998, "songCount": 3} for each in ("a1", "a2")]
        if endpoint == "getArtist":
            return {"artist": {"id": "ar", "name": "The Tides", "album": albums}}
        if endpoint == "getAlbum":
            album = next((album for album in albums if album["id"] == identifier), None)
            return {"album": {**album, "song": server.songs([f"{identifier}{number}" for number in (1, 2, 3)])}} if album else missing
        if endpoint == "getSong":
            return {"song": server.songs([identifier])[0]} if identifier.startswith("a") else missing
        if endpoint == "getStarred2":
            return {"starred2": {"song": server.songs(server.stars)}}
        if endpoint in ("star", "unstar"):
            server.stars = [song for song in server.stars if song not in query["id"]] + (query["id"] if endpoint == "star" else [])
        if endpoint == "search3":
            some = lambda name, items: items[:int(first(name))]  # noqa: E731
            return {"searchResult3": {"artist": some("artistCount", [{"id": "ar", "name": "The\nTides", "albumCount": 2}]), "album": some("albumCount", albums),
                                      "song": some("songCount", server.songs(["a11", "a21"]))}}
        if endpoint == "getPlaylists":
            return {"playlists": {"playlist": [{key: value for key, value in each.items() if key != "entry"} for each in server.playlists.values()]}}
        if endpoint == "getPlaylist":
            return {"playlist": server.playlists[identifier]} if identifier in server.playlists else missing
        if endpoint == "createPlaylist":
            made = {"id": f"p{len(server.playlists)}", "name": first("name"), "owner": first("u"), "entry": server.songs(query.get("songId", []))}
            server.playlists[made["id"]] = made
            return {"playlist": made}
        if endpoint == "updatePlaylist":
            playlist = server.playlists[first("playlistId")]
            unwanted = {int(number) for number in query.get("songIndexToRemove", [])}
            playlist["entry"] = [song for number, song in enumerate(playlist["entry"]) if number not in unwanted] + server.songs(query.get("songIdToAdd", []))
        if endpoint == "getBookmarks":
            return {"bookmarks": {"bookmark": list(server.bookmarks.values())}}
        if endpoint == "createBookmark" and server.keeps_bookmarks:
            server.bookmarks[identifier] = {"entry": {"id": identifier}, "position": int(first("position")), "comment": first("comment")}
        if endpoint == "getRandomSongs":
            return {"randomSongs": {"song": server.songs(["a11", "a12"])}}
        if endpoint == "getPlayQueue" and server.queue:
            return {"playQueue": server.queue}
        return {}


class FakePhone(ThreadingHTTPServer):
    """Takes notifications the way ntfy does."""

    daemon_threads = True

    def __init__(self):
        super().__init__(("127.0.0.1", 0), FakePhoneHandler)
        self.heard, self.status = [], 200
        threading.Thread(target=self.serve_forever, args=(0.01,), daemon=True).start()

    url = property(lambda self: f"http://127.0.0.1:{self.server_port}/secret-topic")


class FakePhoneHandler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"])).decode()
        self.server.heard.append((self.path, dict(self.headers), body))
        self.send_response(self.server.status)
        self.send_header("Content-Length", "0")
        self.end_headers()


class ServerTest(unittest.TestCase):
    def setUp(self):
        # No test may open the app of whoever runs it.
        apps = mock.patch.object(mcp, "APPS", [])
        apps.start()
        self.addCleanup(apps.stop)
        self.music = FakeNavidrome()
        self.addCleanup(self.music.server_close)
        self.addCleanup(self.music.shutdown)
        salt = "0123456789ab"
        self.settings = {"urls": [self.music.url], "user": "listener", "salt": salt, "token": mcp.hashlib.md5((PASSWORD + salt).encode()).hexdigest()}
        self.tools = mcp.Tools(mcp.Navidrome(self.settings))
        self.tools.patience = self.tools.patience_after_call = 0.2

    def phone(self):
        phone = FakePhone()
        self.addCleanup(phone.server_close)
        self.addCleanup(phone.shutdown)
        return phone

    def call(self, tool, /, **arguments):
        return self.tools.call(tool, arguments, "Harbor")

    def requests(self):
        box = next((each for each in self.music.bookmarks.values() if each["comment"].startswith(mcp.BOX_START)), None)
        return json.loads(box["comment"])["requests"] if box else None


class ToolTests(ServerTest):
    def test_search_gives_references_that_other_tools_take(self):
        lines = self.call("search", text="tides").splitlines()
        self.assertEqual(lines[0], "artist:ar — The Tides · 2 albums")
        self.assertEqual(lines[1], "album:a1 — Album a1 · The Tides · 1998 · 3 songs")
        self.assertIn("song:a11 — Song a11 · The Tides · Album a1 · 2:05", lines)
        self.assertIn("Album a1 · The Tides, 3 songs", self.call("browse", music="album:a1"))
        self.assertTrue(all(line.startswith("album:") for line in self.call("search", text="tides", kind="album").splitlines()))
        self.assertEqual(self.call("search", text="slow", kind="playlist"), "playlist:p0 — Slow evening · 0 songs")

    def test_a_playlist_is_made_and_changed(self):
        answer = self.call("create_playlist", name="Harbor nights", music=["album:a1", "song:a11", "song:a21"])
        reference = answer.split()[1]
        entries = lambda: [song["id"] for song in self.music.playlists[reference[9:]]["entry"]]  # noqa: E731
        self.assertEqual(entries(), ["a11", "a12", "a13", "a21"])
        self.assertIn("Added 2 songs", self.call("add_to_playlist", playlist=reference, music=["album:a2"]))
        self.assertEqual(entries(), ["a11", "a12", "a13", "a21", "a22", "a23"])
        self.call("remove_from_playlist", playlist=reference, songs=["song:a11", "song:a22"])
        self.assertEqual(entries(), ["a12", "a13", "a21", "a23"])
        self.assertEqual([request["do"] for request in self.requests()], ["refresh"])

    def test_long_playlists_are_sent_in_parts(self):
        songs = self.music.songs([f"a{number}" for number in range(1000, 1250)])
        with mock.patch.object(self.tools.server, "look_up", return_value=("Much", songs)):
            self.call("create_playlist", name="Much", music=["artist:ar"])
        self.assertEqual(len(self.music.playlists["p1"]["entry"]), 250)

    def test_favorites(self):
        self.call("set_favorite", songs=["song:a11", "song:a12"])
        self.call("set_favorite", songs=["song:a11"], favorite=False)
        self.assertEqual(self.music.stars, ["a12"])
        self.assertIn("Favorites, 1 song", self.call("browse", music="favorites"))

    def test_play_waits_in_the_box(self):
        answer = self.call("play", music=["album:a1"], shuffle=True)
        self.assertIn("has not confirmed", answer)
        request = self.requests()[0]
        self.assertEqual({key: request[key] for key in ("do", "music", "when", "device", "shuffle", "from")},
                         {"do": "play", "music": ["album:a1"], "when": "now", "device": "iphone", "shuffle": True, "from": "Harbor"})
        # Only the newest wish for a device stays, next to what is not about playing now.
        self.call("download", music=["album:a2"])
        self.call("play", music=["song:a21"], device="mac")
        self.call("play", music=["song:a22"])
        self.assertEqual([(each["do"], each["music"], each["device"]) for each in self.requests()],
                         [("download", ["album:a2"], "iphone"), ("play", ["song:a21"], "mac"), ("play", ["song:a22"], "iphone")])
        self.assertIn("download album:a2 on iPhone", self.call("status"))

    def test_play_says_when_the_device_follows(self):
        self.tools.patience = 5
        self.music.queue = {"entry": self.music.songs(["a21"]), "current": "a21", "changed": "1", "changedBy": "Backwater iPhone 0000"}
        saved = {"entry": self.music.songs(["a11", "a12"]), "current": "a11", "changed": "2", "changedBy": "Backwater iPhone 0000"}
        threading.Timer(0.3, lambda: setattr(self.music, "queue", saved)).start()
        self.assertEqual(self.call("play", music=["album:a1"]), "Album a1 · The Tides: playing on the iPhone.")

    def test_a_notification_calls_the_closed_app(self):
        phone = self.phone()
        self.tools.notify = {"url": phone.url, "headers": {"Authorization": "Bearer key"}}
        self.assertIn("the iPhone was notified", self.call("play", music=["album:a1"]))
        self.assertIn("the iPad was notified", self.call("download", music=["album:a1"], device="ipad"))
        self.call("play", music=["album:a1"], device="mac")
        self.call("create_playlist", name="Harbor")
        self.assertEqual(len(phone.heard), 2)
        path, headers, body = phone.heard[0]
        self.assertEqual((path, headers["Title"], headers["Click"], headers["Authorization"]), ("/secret-topic", "Backwater", "backwater://", "Bearer key"))
        # What is played is nobody else's business.
        self.assertNotRegex(json.dumps(headers) + body, "a1|Tides|Album|listener")

    def test_a_failed_notification_leaves_the_request(self):
        phone = self.phone()
        phone.status = 403
        self.tools.notify = {"url": phone.url}
        for tool in "play", "download":
            answer = self.call(tool, music=["album:a1"])
            self.assertIn("did not take the notification: error 403", answer)
            self.assertNotIn("secret-topic", answer)
        self.assertEqual([each["do"] for each in self.requests()], ["play", "download"])

    def test_the_app_on_this_mac_is_opened(self):
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(mcp, "APPS", [Path(folder) / "missing.app", Path(folder)]), \
                mock.patch.object(mcp.sys, "platform", "darwin"), mock.patch.object(mcp.subprocess, "run") as run:
            run.return_value.returncode = 0
            self.assertIn("Backwater was opened on this Mac", self.call("play", music=["album:a1"], device="mac"))
            self.assertEqual(run.call_args.args[0], ["open", folder])
            self.call("play", music=["album:a1"])
            self.assertEqual(run.call_count, 1)

    def test_old_requests_go(self):
        self.call("download", music=["album:a1"])
        self.call("play", music=["album:a1"], when="last")
        with mock.patch.object(mcp.time, "time", return_value=time.time() + 2 * 86_400):
            self.call("download", music=["album:a2"])
        self.assertEqual([(each["do"], each["music"]) for each in self.requests()], [("download", ["album:a1"]), ("download", ["album:a2"])])

    def test_the_box_stays_short(self):
        songs = [f"song:a{number:022}" for number in range(50)]
        for _ in range(4):
            self.call("download", music=songs)
        self.assertEqual(len(self.requests()), 2)

    def test_the_box_is_a_bookmark_that_replaces_no_other(self):
        self.call("download", music=["album:a1"])
        self.call("download", music=["album:a2"])
        self.assertEqual(sorted(self.music.bookmarks), ["a11", "a12"])
        self.assertEqual(self.music.bookmarks["a11"]["comment"], "My place")
        self.assertEqual(len(self.requests()), 2)
        self.assertEqual(self.call("playlists"), "playlist:p0 — Slow evening · 0 songs")

    def test_mistakes_are_explained(self):
        for name, arguments, words in [
            ("browse", {"music": "Album a1"}, "is not a reference"),
            ("play", {"music": []}, "1 to 50"),
            ("play", {"music": ["album:a1"], "when": "soon"}, "one of: now, next, last"),
            ("play", {"music": ["album:zz"]}, "not found"),
            ("play", {"tune": "x", "music": ["album:a1"]}, "unknown"),
            ("search", {}, "is missing"),
            ("search", {"text": "x", "limit": True}, "type integer"),
            ("add_to_playlist", {"playlist": "album:a1", "music": ["album:a1"]}, "playlist only"),
            ("remove_from_playlist", {"playlist": "playlist:p0", "songs": ["album:a1"]}, "songs only"),
        ]:
            with self.subTest(name=name, arguments=arguments), self.assertRaisesRegex(mcp.Failure, words):
                self.tools.call(name, arguments, None)
        self.assertIsNone(self.requests())


class ConnectionTests(ServerTest):
    def test_the_second_address_is_used_when_the_first_is_away(self):
        server = mcp.Navidrome({**self.settings, "urls": ["http://127.0.0.1:1", self.music.url]})
        self.assertEqual(len(server.playlists()), 1)

    def test_requests_go_through_the_first_address_when_it_is_back(self):
        home, server = self.music, FakeNavidrome()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        tools = mcp.Tools(mcp.Navidrome({**self.settings, "urls": [home.url, server.url]}))
        home.down = True
        tools.call("playlists", {}, None)
        home.down = False
        tools.call("download", {"music": ["album:a1"]}, None)
        self.assertEqual((home.count("createBookmark"), server.count("createBookmark")), (1, 0))

    def test_a_change_is_sent_once(self):
        self.tools.server.ask("ping")
        self.music.down = True
        with self.assertRaisesRegex(mcp.Failure, "did not confirm"):
            self.tools.server.change("star", ("id", "a11"))
        self.assertEqual(self.music.count("star"), 1)

    def test_the_sign_in_does_not_follow_to_another_server_or_into_an_error(self):
        other = FakeNavidrome()
        self.addCleanup(other.server_close)
        self.addCleanup(other.shutdown)
        self.music.moved_to = other.url
        with self.assertRaises(mcp.Failure) as caught:
            self.tools.server.playlists()
        self.assertEqual(other.asked, [])
        self.assertNotIn(self.settings["token"], str(caught.exception))

    def test_a_refused_password_is_named(self):
        with self.assertRaisesRegex(mcp.Failure, "no longer accepts"):
            mcp.Navidrome({**self.settings, "token": "0"}).playlists()


class SettingsTests(ServerTest):
    def setUp(self):
        super().setUp()
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.path = Path(folder.name) / "inside" / "config.json"
        change = mock.patch.dict(os.environ, {"BACKWATER_MCP_CONFIG": str(self.path)})
        change.start()
        self.addCleanup(change.stop)

    def sign_in(self, password=PASSWORD):
        with mock.patch.object(sys, "stdin", io.StringIO(password + "\n")), mock.patch("sys.stdout", io.StringIO()), mock.patch("sys.stderr", io.StringIO()):
            return mcp.main(["login", "--url", self.music.url + "/", "--user", "listener", "--password-stdin"])

    def test_signing_in_keeps_no_password(self):
        self.assertEqual(self.sign_in(), 0)
        self.assertNotIn(PASSWORD, self.path.read_text())
        self.assertEqual(self.path.stat().st_mode & 0o777, 0o600)
        self.assertEqual(self.requests(), [])
        self.assertEqual(mcp.load_settings()["urls"], [self.music.url])

    def test_signing_in_works_where_bookmarks_are_not_permitted(self):
        self.music.refused = ("createBookmark",)
        self.assertEqual(self.sign_in(), 0)
        with self.assertRaisesRegex(mcp.Failure, "not permitted"):
            self.call("play", music=["album:a1"])
        self.assertIn("Created", self.call("create_playlist", name="Harbor"))

    def test_a_dropped_request_is_not_called_done(self):
        self.music.keeps_bookmarks = False
        self.assertEqual(self.sign_in(), 0)
        for tool in "play", "download":
            with self.assertRaisesRegex(mcp.Failure, "does not keep bookmarks"):
                self.call(tool, music=["album:a1"])

    def test_a_wrong_password_keeps_nothing(self):
        self.assertEqual(self.sign_in("wrong"), 1)
        self.assertFalse(self.path.exists())

    def test_settings_that_others_can_read_are_refused(self):
        self.sign_in()
        self.path.chmod(0o644)
        with self.assertRaisesRegex(mcp.Failure, "chmod 600"):
            mcp.load_settings()

    def test_notifications_are_set_up_once(self):
        self.sign_in()
        phone = self.phone()
        with mock.patch("sys.stdout", io.StringIO()), mock.patch("sys.stderr", io.StringIO()) as problems:
            self.assertEqual(mcp.main(["notify", "--url", phone.url]), 0)
            self.sign_in()
            self.assertEqual(mcp.main(["notify"]), 0)
            self.assertEqual((len(phone.heard), mcp.load_settings()["notify"]), (2, {"url": phone.url}))
            self.assertEqual(mcp.main(["notify", "--off"]), 0)
            self.assertNotIn("notify", mcp.load_settings())
            phone.status = 500
            self.assertEqual(mcp.main(["notify", "--url", phone.url]), 1)
            self.assertNotIn("notify", mcp.load_settings())
            self.assertNotIn("secret-topic", problems.getvalue())
            with mock.patch.object(mcp, "send_notification") as send:
                mcp.main(["notify"])
                self.assertRegex(send.call_args.args[0]["url"], r"^https://ntfy\.sh/backwater-[\w-]{20}$")

    def test_standard_input_and_output(self):
        self.sign_in()
        messages = [
            {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "harbor", "version": "1"}}},
            {"jsonrpc": "2.0", "method": "notifications/initialized"},
            {"jsonrpc": "2.0", "id": 2, "method": "tools/list"},
            {"jsonrpc": "2.0", "id": "three", "method": "tools/call", "params": {"name": "download", "arguments": {"music": ["album:a1"]}}},
        ]
        text = "\n".join(map(json.dumps, messages)) + "\nnot json\n"
        result = subprocess.run([sys.executable, "-B", str(Path(mcp.__file__))], input=text, capture_output=True, text=True, timeout=30, check=True)
        answers = [json.loads(line) for line in result.stdout.splitlines()]
        self.assertEqual([answer["id"] for answer in answers], [1, 2, "three", None])
        self.assertEqual(answers[0]["result"]["protocolVersion"], "2025-06-18")
        self.assertEqual(len(answers[1]["result"]["tools"]), len(mcp.TOOLS))
        self.assertFalse(answers[2]["result"]["isError"])
        self.assertEqual(answers[3]["error"]["code"], -32700)
        self.assertEqual(self.requests()[0]["from"], "harbor")
        self.assertEqual(result.stderr, "")

    def test_an_assistant_hears_that_nobody_signed_in(self):
        answer = mcp.Protocol().answer({"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": "playlists"}})
        self.assertTrue(answer["result"]["isError"])
        self.assertIn("login", answer["result"]["content"][0]["text"])


class ProtocolTests(ServerTest):
    meta = {mcp.META + "protocolVersion": mcp.MODERN, mcp.META + "clientCapabilities": {}, mcp.META + "clientInfo": {"name": "harbor", "title": "Harbor", "version": "1"}}

    def ask(self, method, **params):
        return mcp.Protocol(self.tools).answer({"jsonrpc": "2.0", "id": 7, "method": method, "params": params})

    def test_the_current_revision(self):
        found = self.ask("server/discover", _meta=self.meta)["result"]
        self.assertEqual((found["resultType"], found["supportedVersions"][0]), ("complete", mcp.MODERN))
        self.assertEqual(found["_meta"][mcp.META + "serverInfo"]["name"], "backwater")
        self.assertEqual(self.ask("tools/list", _meta=self.meta)["result"]["resultType"], "complete")
        result = self.ask("tools/call", _meta=self.meta, name="download", arguments={"music": ["song:a11"]})["result"]
        self.assertFalse(result["isError"])
        self.assertEqual(self.requests()[0]["from"], "Harbor")

    def test_protocol_errors(self):
        code = lambda answer: answer["error"]["code"]  # noqa: E731
        self.assertEqual(code(self.ask("tools/list", _meta={**self.meta, mcp.META + "protocolVersion": "1999-01-01"})), -32022)
        self.assertEqual(code(self.ask("tools/list", _meta={mcp.META + "protocolVersion": mcp.MODERN})), -32602)
        self.assertEqual(code(self.ask("resources/list", _meta=self.meta)), -32601)
        self.assertEqual(code(self.ask("tools/call", _meta=self.meta, name="format_disk")), -32602)
        self.assertEqual(code(mcp.Protocol(self.tools).answer([])), -32600)
        self.assertIsNone(mcp.Protocol(self.tools).answer({"jsonrpc": "2.0", "method": "notifications/cancelled"}))

    def test_descriptions_are_complete(self):
        for tool in mcp.TOOLS:
            self.assertTrue(hasattr(mcp.Tools, "do_" + tool["name"]))
            self.assertTrue(set(tool["inputSchema"].get("required", [])) <= set(tool["inputSchema"]["properties"]))


class HTTPTests(ServerTest):
    def setUp(self):
        super().setUp()
        self.http = mcp.HTTPServer(("127.0.0.1", 0), mcp.Protocol(self.tools), "secret key", ["https://friend.example"])
        threading.Thread(target=self.http.serve_forever, args=(0.01,), daemon=True).start()
        self.addCleanup(self.http.server_close)
        self.addCleanup(self.http.shutdown)

    def post(self, message, path="/mcp", method="POST", **headers):
        headers = {"Authorization": "Bearer secret key", **{name.replace("_", "-"): value for name, value in headers.items()}}
        request = urllib.request.Request(f"http://127.0.0.1:{self.http.server_port}{path}", json.dumps(message).encode() if message is not None else None,
                                         {name: value for name, value in headers.items() if value}, method=method)
        try:
            with urllib.request.urlopen(request, timeout=10) as answer:
                body = answer.read()
                return answer.status, json.loads(body) if body else None
        except urllib.error.HTTPError as error:
            body = error.read()
            return error.code, json.loads(body) if body else None

    listing = {"jsonrpc": "2.0", "id": 1, "method": "tools/list"}

    def test_older_clients(self):
        status, answer = self.post(self.listing, MCP_Protocol_Version="2025-06-18")
        self.assertEqual((status, len(answer["result"]["tools"])), (200, len(mcp.TOOLS)))
        self.assertEqual(self.post({"jsonrpc": "2.0", "method": "notifications/initialized"}), (202, None))

    def test_current_clients(self):
        message = {**self.listing, "method": "tools/call", "params": {"_meta": ProtocolTests.meta, "name": "playlists"}}
        right = {"MCP_Protocol_Version": mcp.MODERN, "Mcp_Method": "tools/call", "Mcp_Name": "playlists"}
        self.assertEqual(self.post(message, **right)[0], 200)
        for name in right:
            status, answer = self.post(message, **{**right, name: "other"})
            self.assertEqual((status, answer["error"]["code"]), (400, -32020))
        unknown = {**self.listing, "method": "tasks/list", "params": {"_meta": ProtocolTests.meta}}
        self.assertEqual(self.post(unknown, MCP_Protocol_Version=mcp.MODERN, Mcp_Method="tasks/list")[0], 404)

    def test_only_who_has_the_key_and_a_known_origin(self):
        self.assertEqual(self.post(self.listing, Authorization="")[0], 401)
        self.assertEqual(self.post(self.listing, Authorization="Bearer other")[0], 401)
        self.assertEqual(self.post(self.listing, Origin="https://elsewhere.example")[0], 403)
        self.assertEqual(self.post(self.listing, Origin="https://friend.example")[0], 200)
        self.assertEqual(self.post(self.listing, path="/")[0], 404)
        self.assertEqual(self.post(None, method="GET")[0], 405)


if __name__ == "__main__":
    unittest.main()
