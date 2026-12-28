#!/usr/bin/env python3
"""Lets an assistant use the music of a Navidrome server and ask Backwater to play or download it.

An MCP server in one file, with nothing to install. It talks to Navidrome. What is meant for a phone waits in the
comment of a bookmark, which is private to the account and which Backwater reads while it is open or playing.
A notification can wake it when it is closed. It goes through Apple's push service, or to an address of your
choice, and never names the music.

    backwater_mcp.py login --url https://music.example.org --user me
    backwater_mcp.py notify               # optional, for the closed app
    backwater_mcp.py                      # speaks MCP over standard input and output
    backwater_mcp.py http --port 8765     # speaks MCP over HTTP, for assistants that need an address
"""
from __future__ import annotations

import argparse
import base64
import getpass
import hashlib
import hmac
import json
import os
import re
import secrets
import stat
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

VERSION = "1.3.0"
SERVER_INFO = {"name": "backwater", "title": "Backwater", "version": VERSION}
MODERN = "2026-07-28"
LEGACY = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
META = "io.modelcontextprotocol/"

APP_ID = "app.backwater.music"
BOX_START = '{"backwater"'
BOX_LIMIT = 4000
PUSH_START = '{"backwater-push"'
PUSH_STYLES = ["alert", "silent"]
DONE_START = '{"backwater-done"'
CONTROLS = ["pause", "resume", "stop", "next", "previous", "close"]
#: A pause that arrives minutes later would only surprise whoever listens by then.
LIFETIMES = {"play": 86_400, "download": 14 * 86_400, "refresh": 3_600, **dict.fromkeys(CONTROLS, 120)}
#: The app has these in the language of the device. They say only that something waits.
ASKED, CONTROLLED = "An assistant asked for music.", "An assistant controls the music."
DEVICES = ["iphone", "ipad", "mac"]
DEVICE_NAMES = {"iphone": "iPhone", "ipad": "iPad", "mac": "Mac"}
KINDS = ["song", "album", "artist", "playlist"]
CHUNK = 100

INSTRUCTIONS = (
    "Music of the user's own Navidrome server and the Backwater app that plays it. "
    "Search first: every result starts with a reference such as album:ID, and the other tools take those references. "
    "\"favorites\" stands for the favorite songs. Playlists and favorites change on the server at once. "
    "Playing and downloading happen on the user's device, when Backwater is open or playing there, "
    "or when the user set up a notification that starts it. "
    "pause, resume, stop, next, previous and close control the music there. "
    "Report such a request as done only when the answer does not say \"asked\"."
)


class Failure(Exception):
    """Something to tell the assistant, in words it can act on."""


# --- Settings -----------------------------------------------------------------------------------------------


def settings_path() -> Path:
    custom = os.environ.get("BACKWATER_MCP_CONFIG")
    return Path(custom).expanduser() if custom else Path.home() / ".config" / "backwater-mcp" / "config.json"


def address(text: str) -> str:
    parts = urllib.parse.urlsplit(text if "://" in text else "https://" + text)
    if parts.scheme not in ("http", "https") or not parts.hostname or parts.username or parts.query:
        raise Failure(f"{clean(text)} is not the address of a server.")
    return urllib.parse.urlunsplit((parts.scheme, parts.netloc, parts.path.rstrip("/"), "", ""))


def load_settings() -> dict:
    path = settings_path()
    try:
        check_private(path)
    except OSError:
        raise Failure(f"Not signed in yet. Run: python3 {Path(__file__).name} login --url ADDRESS --user NAME") from None
    try:
        settings = json.loads(path.read_text("utf-8"))
        assert settings["urls"] and settings["user"] and settings["salt"] and settings["token"]
    except (ValueError, KeyError, TypeError, AssertionError):
        raise Failure(f"{path} is not complete. Sign in again.") from None
    return settings


def check_private(path: Path) -> None:
    mode = path.stat().st_mode
    if os.name == "posix" and mode & (stat.S_IRWXG | stat.S_IRWXO):
        raise Failure(f"Other users can read {path}. Run: chmod 600 {path}")


def save_settings(settings: dict) -> Path:
    return save_private(settings_path(), settings)


def save_private(path: Path, contents: dict) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    draft = path.with_name(path.name + ".new")
    draft.unlink(missing_ok=True)
    with os.fdopen(os.open(draft, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w", encoding="utf-8") as file:
        json.dump(contents, file, indent=2)
        file.write("\n")
    os.replace(draft, path)
    return path


# --- Navidrome ----------------------------------------------------------------------------------------------


class NoRedirect(urllib.request.HTTPRedirectHandler):
    """An address carries the sign-in, so it never goes on to another server."""

    def redirect_request(self, *_):
        return None


class Navidrome:
    def __init__(self, settings: dict):
        self.user = settings["user"]
        self.device = settings.get("device", "iphone")
        self._sign_in = [("u", self.user), ("t", settings["token"]), ("s", settings["salt"]), ("v", "1.16.1"),
                         ("c", "Backwater MCP"), ("f", "json")]
        self._headers = {"User-Agent": f"Backwater-MCP/{VERSION}", "Accept": "application/json", **settings.get("headers", {})}
        self._urls = [url.rstrip("/") for url in settings["urls"]]
        self._working: str | None = None
        self._opener = urllib.request.build_opener(NoRedirect)

    def _send(self, base: str, endpoint: str, query, timeout: float) -> dict:
        address = f"{base}/rest/{endpoint}?" + urllib.parse.urlencode([*self._sign_in, *query])
        # Errors name the server but never the whole address, which holds the sign-in.
        host = urllib.parse.urlsplit(base).netloc
        try:
            with self._opener.open(urllib.request.Request(address, headers=self._headers), timeout=timeout) as answer:
                body = json.load(answer)["subsonic-response"]
        except urllib.error.HTTPError as error:
            error.close()
            raise Failure(f"{host} answered with error {error.code}.") from None
        except (ValueError, KeyError, TypeError):
            raise Failure(f"{host} did not answer like a Navidrome server.") from None
        except (OSError, urllib.error.URLError):
            raise ConnectionError(host) from None
        if body.get("status") != "ok":
            problem = body.get("error") or {}
            raise Failure("The server no longer accepts the saved sign-in." if problem.get("code") in (40, 41, 44)
                          else f"The server said: {problem.get('message') or 'unknown error'}")
        return body

    def _find_address(self) -> str:
        for position, url in enumerate(self._urls):
            try:
                self._send(url, "ping", [], timeout=10 if position == len(self._urls) - 1 else 3)
            except ConnectionError:
                continue
            self._working = url
            return url
        raise Failure("The music server cannot be reached.")

    def prefer_first_address(self) -> None:
        if self._working != self._urls[0]:
            self._find_address()

    def ask(self, endpoint: str, *query) -> dict:
        """Reads something. When the address stopped working, the others are tried too."""
        if self._working:
            try:
                return self._send(self._working, endpoint, query, timeout=20)
            except ConnectionError:
                self._working = None
        try:
            return self._send(self._find_address(), endpoint, query, timeout=20)
        except ConnectionError:
            self._working = None
            raise Failure("The music server stopped answering.") from None

    def change(self, endpoint: str, *query) -> dict:
        """Changes something. It is sent once, because a lost answer does not mean that nothing happened."""
        base = self._working or self._find_address()
        try:
            return self._send(base, endpoint, query, timeout=30)
        except ConnectionError:
            self._working = None
            raise Failure("The server did not confirm the change. Look whether it was made before you try again.") from None

    # Reading

    def playlists(self) -> list[dict]:
        return as_list(self.ask("getPlaylists").get("playlists", {}).get("playlist"))

    def playlist(self, identifier: str) -> dict:
        return self.ask("getPlaylist", ("id", identifier)).get("playlist", {})

    def favorites(self) -> list[dict]:
        songs = as_list(self.ask("getStarred2").get("starred2", {}).get("song"))
        return sorted(songs, key=lambda song: song.get("starred", ""), reverse=True)

    def look_up(self, reference: str) -> tuple[str, list[dict]]:
        """The name of what a reference stands for, and its songs."""
        kind, identifier = split(reference)
        if kind == "favorites":
            return "Favorites", self.favorites()
        if kind == "song":
            song = self.ask("getSong", ("id", identifier)).get("song", {})
            return describe_song(song), [song]
        if kind == "album":
            album = self.ask("getAlbum", ("id", identifier)).get("album", {})
            return named(album), as_list(album.get("song"))
        if kind == "playlist":
            playlist = self.playlist(identifier)
            return clean(playlist.get("name")), as_list(playlist.get("entry"))
        artist = self.ask("getArtist", ("id", identifier)).get("artist", {})
        songs: list[dict] = []
        for album in as_list(artist.get("album")):
            songs += self.look_up("album:" + album["id"])[1]
        return clean(artist.get("name")), songs


def as_list(value) -> list:
    return value if isinstance(value, list) else [] if value is None else [value]


def clean(text) -> str:
    return " ".join(str(text or "").split())


def named(album: dict) -> str:
    return " · ".join(part for part in (clean(album.get("name")), clean(album.get("artist"))) if part)


def describe_song(song: dict) -> str:
    return " · ".join(part for part in (clean(song.get("title")), clean(song.get("artist")), clean(song.get("album"))) if part)


def count(number: int, word: str = "song") -> str:
    return f"{number} {word}" + ("" if number == 1 else "s")


def split(reference) -> tuple[str, str]:
    if reference == "favorites":
        return "favorites", ""
    kind, _, identifier = str(reference).partition(":")
    if kind not in KINDS or not identifier or any(letter.isspace() for letter in identifier):
        raise Failure(f"\"{clean(reference)[:80]}\" is not a reference. Search first and use what stands at the start of a result, such as album:ID.")
    return kind, identifier


# --- What waits for the app ---------------------------------------------------------------------------------


class RequestBox:
    """A bookmark of the account. Its comment holds what the app still has to do.

    With `push`, which is "alert" or "silent", it also asks the app to say where Apple can reach the device. Each device
    answers in a bookmark of its own, so the app and this server never write over each other.
    """

    def __init__(self, server: Navidrome, push: str | None = None):
        self.server = server
        self.push = push
        self._lock = threading.Lock()

    def _bookmarks(self) -> list[dict]:
        return as_list(self.server.ask("getBookmarks").get("bookmarks", {}).get("bookmark"))

    @staticmethod
    def _find(bookmarks: list[dict]) -> dict | None:
        return next((bookmark for bookmark in bookmarks if str(bookmark.get("comment", "")).startswith(BOX_START)), None)

    def _song(self, bookmarks: list[dict]) -> str:
        """A bookmark needs a song, and a song has only one bookmark. One that is there already is never replaced."""
        box = self._find(bookmarks)
        if box:
            return box["entry"]["id"]
        taken = {bookmark["entry"]["id"] for bookmark in bookmarks}
        songs = as_list(self.server.ask("getRandomSongs", ("size", 100)).get("randomSongs", {}).get("song"))
        free = next((song["id"] for song in songs if song["id"] not in taken), None)
        if free is None:
            raise Failure("The library has no song that could carry the requests.")
        return free

    def _write(self, bookmarks: list[dict], requests: list[dict], push: str | None = None) -> None:
        # A server on another computer may use the same box without knowing about push.
        push = push or self.push or self._contents(self._find(bookmarks)).get("push")
        contents = {"backwater": 1, **({"push": push} if push in PUSH_STYLES else {}), "requests": requests}
        song, comment = self._song(bookmarks), json.dumps(contents, ensure_ascii=False, separators=(",", ":"))
        self.server.change("createBookmark", ("id", song), ("position", 0), ("comment", comment))
        # A server can be set up to accept a bookmark and drop it.
        if (self._find(self._bookmarks()) or {}).get("comment") != comment:
            raise Failure("The music server does not keep bookmarks, and requests for the app wait in one.")

    @staticmethod
    def _contents(bookmark: dict | None) -> dict:
        try:
            contents = json.loads((bookmark or {}).get("comment", ""))
        except (ValueError, TypeError):
            return {}
        return contents if isinstance(contents, dict) else {}

    def _read(self, box: dict | None, now: float) -> list[dict]:
        return [request for request in as_list(self._contents(box).get("requests"))
                if isinstance(request, dict) and now - request.get("at", 0) < LIFETIMES.get(request.get("do"), 0)]

    def prepare(self) -> None:
        """The app looks for the bookmark now and then, and often once it is there."""
        with self._lock:
            bookmarks = self._bookmarks()
            if self._find(bookmarks) is None:
                self._write(bookmarks, [])

    def waiting(self) -> list[dict]:
        """What no device has answered. Only the controls get an answer, so music that already plays is here too."""
        with self._lock:
            bookmarks = self._bookmarks()
            answers = self._answers(bookmarks)
            return [request for request in self._read(self._find(bookmarks), time.time()) if request.get("id") not in answers]

    @staticmethod
    def _replaced_by(request: dict) -> list[str]:
        """Only the newest wish counts, so these earlier requests for the same device have no use any more."""
        if request["do"] in ("stop", "close") or request["do"] == "play" and request["when"] == "now":
            return ["play", *CONTROLS]
        return ["pause", "resume"] if request["do"] in ("pause", "resume") else []

    def add(self, request: dict) -> str:
        """Leaves a request, and gives the name under which the device answers it."""
        with self._lock:
            now = int(time.time())
            # A gate in front of the public address may let less through than the one at home.
            self.server.prefer_first_address()
            bookmarks = self._bookmarks()
            requests = self._read(self._find(bookmarks), now)
            replaced, identifier = self._replaced_by(request), secrets.token_hex(4)
            if request["do"] == "refresh":
                requests = [other for other in requests if other["do"] != "refresh"]
            elif replaced:
                requests = [other for other in requests if other["do"] not in replaced or other.get("device") != request["device"]]
            requests.append({"id": identifier, "at": now, **request})
            while len(requests) > 1 and len(json.dumps(requests, ensure_ascii=False)) > BOX_LIMIT:
                requests.pop(0)
            self._write(bookmarks, requests)
            return identifier

    def _answers(self, bookmarks: list[dict]) -> dict[str, dict]:
        """What the devices say they did. Each has a bookmark of its own for that, so the two sides never write over each other."""
        return {answer["id"]: answer for bookmark in bookmarks if str(bookmark.get("comment", "")).startswith(DONE_START)
                for answer in as_list(self._contents(bookmark).get("done")) if isinstance(answer, dict) and isinstance(answer.get("id"), str)}

    def answer(self, identifier: str) -> dict | None:
        return self._answers(self._bookmarks()).get(identifier)

    # Where Apple can reach the devices

    def set_push(self, style: str) -> None:
        """Asks the app for notifications in this style, or ends them. "off" also forgets the devices."""
        with self._lock:
            self.server.prefer_first_address()
            bookmarks = self._bookmarks()
            self.push = None if style == "off" else style
            self._write(bookmarks, self._read(self._find(bookmarks), time.time()), style)
            if style == "off":
                for bookmark in bookmarks:
                    if str(bookmark.get("comment", "")).startswith(PUSH_START):
                        self.server.change("deleteBookmark", ("id", bookmark["entry"]["id"]))

    def devices(self) -> list[dict]:
        """What the devices said about themselves. A token becomes part of an address, so nothing else is let through."""
        found = []
        for bookmark in self._bookmarks():
            if str(bookmark.get("comment", "")).startswith(PUSH_START):
                device = self._contents(bookmark)
                if (device.get("device") in DEVICES and device.get("environment") in ApplePush.hosts
                        and re.fullmatch(r"[0-9a-f]{64,200}", str(device.get("token")))):
                    found.append({**device, "song": bookmark["entry"]["id"]})
        return found

    def forget(self, device: dict) -> None:
        self.server.change("deleteBookmark", ("id", device["song"]))


# --- A closed app -------------------------------------------------------------------------------------------


APPS = [Path("/Applications/Backwater.app"), Path.home() / "Applications" / "Backwater.app"]


def send_notification(target: dict, text: str = ASKED) -> None:
    """It says only that something waits. An automation on the device answers it, and a tap opens the app."""
    headers = {"User-Agent": f"Backwater-MCP/{VERSION}", "Title": "Backwater", "Priority": "low", "Click": "backwater://", **target.get("headers", {})}
    try:
        request = urllib.request.Request(target["url"], data=text.encode(), headers=headers)
        with urllib.request.build_opener(NoRedirect).open(request, timeout=10):
            pass
    except (OSError, ValueError) as error:
        # Whoever knows the whole address can send notifications too, so only the server is named.
        reason = f"error {error.code}" if isinstance(error, urllib.error.HTTPError) else "no answer"
        raise Failure(f"{urllib.parse.urlsplit(target['url']).netloc} did not take the notification: {reason}.") from None


class ApplePush:
    """Wakes Backwater through Apple's push service, with the key of the team that signed the app.

    Apple takes HTTP/2 only, which Python does not speak, so curl sends the notification and openssl signs for it.
    """

    hosts = {"production": "https://api.push.apple.com", "development": "https://api.sandbox.push.apple.com"}
    #: Apple refuses a signature after an hour, and a new one more often than every 20 minutes.
    signature_age = 45 * 60
    rules = {"key_id": r"[A-Z0-9]{10}", "team_id": r"[A-Z0-9]{10}", "topic": r"[A-Za-z0-9.-]{3,155}", "style": "|".join(PUSH_STYLES), "key_path": r"[^\0]+"}

    def __init__(self, settings: dict, box: RequestBox):
        self.settings = settings
        self.box = box

    def _validate(self) -> None:
        for name, rule in self.rules.items():
            if not re.fullmatch(rule, str(self.settings.get(name) or "")):
                raise Failure(f"\"{name}\" of the push service is missing or wrong. Run notify again.")

    def call(self, kinds: list[str], text: str = ASKED, lifetime: int = LIFETIMES["play"]) -> list[str]:
        """Wakes every device of these kinds, and gives the kinds that Apple took a notification for."""
        self._validate()
        reached, problem = [], None
        for device in self.box.devices():
            if device["device"] in kinds:
                try:
                    if self._send(device, text, lifetime):
                        reached.append(device["device"])
                except Failure as error:
                    problem = error
        if problem and not reached:
            raise problem
        return sorted(set(reached), key=DEVICES.index)

    def check(self) -> list[str]:
        """Which of Apple's two services accept the key. All they may complain about is the device, which does not exist."""
        self._validate()
        accepted, reason = [], ""
        signature = self.signature(renew=True)
        for environment in self.hosts:
            _, reason = self._post({"environment": environment, "token": "0" * 64}, signature)
            if reason == "BadDeviceToken":
                accepted.append(environment)
        if not accepted:
            raise Failure(f"Apple does not accept this key: {reason or 'no reason given'}. Look whether the key ID and the team ID belong to it.")
        return accepted

    def _send(self, device: dict, text: str, lifetime: int) -> bool:
        status, reason = self._post(device, self.signature(), text, lifetime)
        if reason == "ExpiredProviderToken":
            status, reason = self._post(device, self.signature(renew=True), text, lifetime)
        if status == 410:
            # Backwater was removed there. If it comes back, it leaves a new address.
            self.box.forget(device)
            return False
        if status != 200:
            raise Failure(f"Apple did not take the notification: {reason or f'error {status}'}.")
        return True

    def _post(self, device: dict, signature: str, text: str = ASKED, lifetime: int = LIFETIMES["play"]) -> tuple[int, str]:
        is_silent = self.settings["style"] == "silent"
        aps = {"content-available": 1, **({} if is_silent else {"alert": {"title": "Backwater", "loc-key": text}})}
        headers = {"authorization": f"bearer {signature}", "content-type": "application/json", "user-agent": f"Backwater-MCP/{VERSION}",
                   "apns-topic": self.settings["topic"], "apns-push-type": "background" if is_silent else "alert",
                   "apns-priority": 5 if is_silent else 10, "apns-expiration": int(time.time()) + lifetime, "apns-collapse-id": "assistant"}
        options = [("url", f"{self.hosts[device['environment']]}/3/device/{device['token']}"), ("data-binary", json.dumps({"aps": aps})),
                   *(("header", f"{name}: {value}") for name, value in headers.items())]
        # Everybody on the computer can see the arguments of a program, so all of this goes through standard input.
        lines = ["http2", "silent", "max-time = 15", 'write-out = "\\n%{http_code}"']
        for name, value in options:
            quoted = value.replace("\\", "\\\\").replace('"', '\\"')
            lines.append(f'{name} = "{quoted}"')
        result = run(["curl", "-q", "--config", "-"], "\n".join(lines).encode())
        body, _, status = result.stdout.decode("utf-8", "replace").rpartition("\n")
        if result.returncode or not status.isdigit():
            raise Failure("curl on this computer cannot speak HTTP/2, which Apple asks for." if result.returncode in (2, 4)
                          else "Apple's push service cannot be reached.")
        try:
            return int(status), clean(json.loads(body)["reason"])[:80]
        except (ValueError, KeyError, TypeError):
            return int(status), ""

    # Signing

    def signature(self, renew: bool = False) -> str:
        """A web token that says who sends. It is kept in a file, because every assistant starts a server of its own."""
        path, now = settings_path().with_name("apns-token.json"), int(time.time())
        owner = {name: self.settings[name] for name in ("key_id", "team_id", "key_path")}
        try:
            check_private(path)
            kept = json.loads(path.read_text("utf-8"))
            if not renew and kept["owner"] == owner and 0 <= now - kept["made"] < self.signature_age:
                return kept["token"]
        except (OSError, ValueError, KeyError, TypeError, Failure):
            pass
        text = b".".join(web64(json.dumps(part, separators=(",", ":")).encode())
                         for part in ({"alg": "ES256", "kid": owner["key_id"]}, {"iss": owner["team_id"], "iat": now}))
        token = (text + b"." + web64(self._sign(text))).decode()
        try:
            save_private(path, {"owner": owner, "made": now, "token": token})
        except OSError:
            # It works without the file too, only less politely.
            pass
        return token

    def _sign(self, text: bytes) -> bytes:
        path = Path(self.settings["key_path"]).expanduser()
        try:
            check_private(path)
        except OSError:
            raise Failure(f"The key of the push service is not at {path}.") from None
        result = run(["openssl", "dgst", "-sha256", "-sign", str(path)], text)
        try:
            assert result.returncode == 0
            return raw_signature(result.stdout)
        except (AssertionError, IndexError, OverflowError):
            raise Failure(f"{path} is not a key for the push service.") from None


def run(command: list[str], text: bytes) -> subprocess.CompletedProcess:
    try:
        return subprocess.run(command, input=text, capture_output=True, timeout=20)
    except FileNotFoundError:
        raise Failure(f"{command[0]} is missing on this computer. The push service needs it.") from None
    except (OSError, subprocess.TimeoutExpired):
        raise Failure(f"{command[0]} did not finish.") from None


def web64(data: bytes) -> bytes:
    return base64.urlsafe_b64encode(data).rstrip(b"=")


def raw_signature(der: bytes) -> bytes:
    """openssl writes the two numbers of a signature as a structure with lengths. A web token has them side by side."""
    assert der[0] == 0x30 and der[1] < 0x80
    first = der[4:4 + der[3]]
    second = der[6 + der[3]:6 + der[3] + der[5 + der[3]]]
    assert der[2] == der[4 + der[3]] == 0x02
    return b"".join(int.from_bytes(number, "big").to_bytes(32, "big") for number in (first, second))


def push_service(settings: dict, server: Navidrome) -> ApplePush | None:
    push = settings.get("apns")
    return ApplePush(push, RequestBox(server, push.get("style"))) if push else None


# --- Tools --------------------------------------------------------------------------------------------------


MUSIC = {"type": "array", "items": {"type": "string"}, "minItems": 1, "maxItems": 50,
         "description": "References from search, browse or playlists: song:ID, album:ID, artist:ID, playlist:ID or favorites."}
DEVICE = {"type": "string", "enum": DEVICES, "description": "Which device. Leave it out for the user's usual one."}


def schema(required: list[str] | None = None, **properties) -> dict:
    result = {"type": "object", "properties": properties, "additionalProperties": False}
    if required:
        result["required"] = required
    return result


def tool(name: str, title: str, description: str, parameters: dict, reads: bool = False, removes: bool = False, repeatable: bool = False) -> dict:
    return {"name": name, "title": title, "description": description, "inputSchema": parameters,
            "annotations": {"title": title, "readOnlyHint": reads, "destructiveHint": removes, "idempotentHint": reads or repeatable, "openWorldHint": False}}


TOOLS = [
    tool("search", "Search the music", "Finds artists, albums, songs and playlists by name. Each line starts with the reference that the other tools need.",
         schema(["text"], text={"type": "string", "minLength": 1, "description": "A name, or an artist and a title together."},
                kind={"type": "string", "enum": KINDS, "description": "Only this kind."},
                limit={"type": "integer", "minimum": 1, "maximum": 50, "default": 10, "description": "Most results of each kind."}), reads=True),
    tool("browse", "Look inside", "Lists the songs of an album, a playlist or the favorites, or the albums of an artist.",
         schema(["music"], music={"type": "string", "description": "One reference, such as album:ID, artist:ID, playlist:ID or favorites."}), reads=True),
    tool("playlists", "List the playlists", "Lists the user's playlists.", schema(), reads=True),
    tool("create_playlist", "Create a playlist", "Makes a new private playlist on the server, with songs or empty. Albums and artists are added song by song.",
         schema(["name"], name={"type": "string", "minLength": 1, "maxLength": 200}, music=MUSIC)),
    tool("add_to_playlist", "Add to a playlist", "Adds music at the end of a playlist. Songs that are already there are left out.",
         schema(["playlist", "music"], playlist={"type": "string", "description": "The playlist, as playlist:ID."}, music=MUSIC), repeatable=True),
    tool("remove_from_playlist", "Remove from a playlist", "Takes songs out of a playlist. The songs stay in the library.",
         schema(["playlist", "songs"], playlist={"type": "string", "description": "The playlist, as playlist:ID."},
                songs={**MUSIC, "description": "The songs, as song:ID."}), removes=True, repeatable=True),
    tool("set_favorite", "Change the favorites", "Adds songs to the favorites or takes them out.",
         schema(["songs"], songs={**MUSIC, "description": "The songs, as song:ID."},
                favorite={"type": "boolean", "default": True, "description": "False takes the songs out."}), removes=True, repeatable=True),
    tool("play", "Play on the device", "Plays music in Backwater on the user's device, or adds it to the queue there. It starts within seconds while "
         "Backwater is open or playing, and also while it is closed if the user set up a notification for that. "
         "Otherwise Backwater offers it the next time it is opened, within a day.",
         schema(["music"], music=MUSIC,
                when={"type": "string", "enum": ["now", "next", "last"], "default": "now", "description": "Now, after the current song, or at the end of the queue."},
                shuffle={"type": "boolean", "default": False}, device=DEVICE)),
    tool("download", "Download to the device", "Asks Backwater to keep music on the user's device for listening without a connection. It begins while Backwater "
         "is open or playing, or the next time it is opened, within two weeks.", schema(["music"], music=MUSIC, device=DEVICE), repeatable=True),
    tool("pause", "Pause the music", "Pauses the music on the user's device. The queue and the place in the song stay.", schema(device=DEVICE), repeatable=True),
    tool("resume", "Go on with the music", "Goes on from where the music was paused. After stop or close there is nothing to go on with, so use play.",
         schema(device=DEVICE), repeatable=True),
    tool("stop", "Stop the music", "Stops the music on the user's device and empties the queue there. Use pause if it should go on later.",
         schema(device=DEVICE), repeatable=True),
    tool("next", "Next song", "Plays the next song of the queue on the user's device.", schema(device=DEVICE)),
    tool("previous", "Previous song", "Plays the song before this one in the queue on the user's device. The first song begins again.", schema(device=DEVICE)),
    tool("close", "Close Backwater", "Stops the music, empties the queue and closes Backwater as far as the device allows. On a Mac and an iPad it really "
         "closes. An iPhone lets no app close itself: there it rests in the background, or stays on the screen if it is there. Use stop if music should follow later.",
         schema(device=DEVICE), repeatable=True),
    tool("status", "See what is going on", "Shows the queue that a device saved last and the requests from the last days.", schema(), reads=True),
]


class Tools:
    #: How long to look for a sign that the device plays what was asked.
    patience = 14.0
    #: A closed app has to start first.
    patience_after_call = 25.0

    def __init__(self, server: Navidrome, notify: dict | None = None, push: ApplePush | None = None):
        self.server = server
        self.notify = notify
        self.push = push
        self.box = push.box if push else RequestBox(server)

    def call(self, name: str, arguments: dict, caller: str | None) -> str:
        definition = next(tool for tool in TOOLS if tool["name"] == name)
        check(arguments, definition["inputSchema"])
        if name in CONTROLS:
            return self._control(name, caller=caller, **arguments)
        method = getattr(self, "do_" + name)
        return method(caller=caller, **arguments) if name in ("play", "download") else method(**arguments)

    # Reading

    def do_search(self, text: str, kind: str | None = None, limit: int = 10) -> str:
        wanted = [kind] if kind else KINDS
        sizes = [(f"{each}Count", limit if each in wanted else 0) for each in ("artist", "album", "song")]
        found = self.server.ask("search3", ("query", text), *sizes).get("searchResult3", {}) if kind != "playlist" else {}
        lines = [f"artist:{artist['id']} — {clean(artist.get('name'))} · {count(artist.get('albumCount', 0), 'album')}" for artist in as_list(found.get("artist"))]
        lines += [album_line(album) for album in as_list(found.get("album"))]
        lines += [song_line(song) for song in as_list(found.get("song"))]
        if "playlist" in wanted:
            words = text.lower().split()
            lines += [playlist_line(playlist) for playlist in self.server.playlists()
                      if all(word in clean(playlist.get("name")).lower() for word in words)][:limit]
        return "\n".join(lines) or f"Nothing found for \"{clean(text)}\". Try fewer words or another spelling."

    def do_browse(self, music: str) -> str:
        kind, identifier = split(music)
        if kind == "artist":
            artist = self.server.ask("getArtist", ("id", identifier)).get("artist", {})
            albums = as_list(artist.get("album"))
            return "\n".join([f"{clean(artist.get('name'))}, {count(len(albums), 'album')}", *map(album_line, albums)])
        name, songs = self.server.look_up(music)
        shown = songs[:300]
        lines = [f"{name}, {count(len(songs))}", *map(song_line, shown)]
        if len(shown) < len(songs):
            lines.append(f"… and {len(songs) - len(shown)} more")
        return "\n".join(lines)

    def do_playlists(self) -> str:
        return "\n".join(map(playlist_line, self.server.playlists())) or "There are no playlists yet."

    def do_status(self) -> str:
        queue = self._saved_queue()
        lines = []
        if queue:
            song = next((song for song in as_list(queue.get("entry")) if song["id"] == queue.get("current")), None)
            lines.append(f"Last queue: {describe_song(song) if song else 'unknown song'}, saved by {place(queue.get('changedBy'))} at {queue.get('changed', '?')}. "
                         "A device saves its queue when the music starts, changes or pauses, so this does not say whether it plays now.")
        else:
            lines.append("No device has saved a queue yet.")
        now = time.time()
        for request in self.box.waiting():
            if request["do"] == "refresh":
                continue
            minutes = int(max(0, now - request["at"]) // 60)
            lines.append(f"Asked {minutes} min ago: {' '.join([request['do'], *request.get('music', [])])} on {DEVICE_NAMES.get(request.get('device'), 'every device')}")
        return "\n".join(lines)

    def _saved_queue(self) -> dict:
        return self.server.ask("getPlayQueue").get("playQueue") or {}

    # Playlists and favorites

    def _songs(self, music: list[str]) -> list[str]:
        """The songs of all references, each once and in order."""
        found: dict[str, None] = {}
        for reference in music:
            for song in self.server.look_up(reference)[1]:
                found[song["id"]] = None
        return list(found)

    def _append(self, playlist: str, songs: list[str]) -> None:
        for start in range(0, len(songs), CHUNK):
            self.server.change("updatePlaylist", ("playlistId", playlist), *(("songIdToAdd", song) for song in songs[start:start + CHUNK]))

    def _own_playlist(self, reference: str) -> dict:
        kind, identifier = split(reference)
        if kind != "playlist":
            raise Failure("This works on a playlist only, given as playlist:ID.")
        return self.server.playlist(identifier)

    def do_create_playlist(self, name: str, music: list[str] | None = None) -> str:
        songs = self._songs(music) if music else []
        made = self.server.change("createPlaylist", ("name", name), *(("songId", song) for song in songs[:CHUNK])).get("playlist")
        if not made:
            raise Failure("The server did not say which playlist it made. List the playlists to see it.")
        self._append(made["id"], songs[CHUNK:])
        self._refresh()
        return f"Created playlist:{made['id']} — {clean(name)} · {count(len(songs))}"

    def do_add_to_playlist(self, playlist: str, music: list[str]) -> str:
        target = self._own_playlist(playlist)
        known = {song["id"] for song in as_list(target.get("entry"))}
        songs = [song for song in self._songs(music) if song not in known]
        self._append(target["id"], songs)
        if songs:
            self._refresh()
        return f"Added {count(len(songs))} to {clean(target.get('name'))}. It has {count(len(known) + len(songs))} now."

    def do_remove_from_playlist(self, playlist: str, songs: list[str]) -> str:
        target = self._own_playlist(playlist)
        unwanted = {self._song(reference) for reference in songs}
        places = [number for number, song in enumerate(as_list(target.get("entry"))) if song["id"] in unwanted]
        # From the end, so the places of the others stay the same.
        for start in range(0, len(places), CHUNK):
            part = sorted(places, reverse=True)[start:start + CHUNK]
            self.server.change("updatePlaylist", ("playlistId", target["id"]), *(("songIndexToRemove", number) for number in part))
        if places:
            self._refresh()
        return f"Removed {count(len(places))} from {clean(target.get('name'))}."

    @staticmethod
    def _song(reference: str) -> str:
        kind, identifier = split(reference)
        if kind != "song":
            raise Failure("This works on songs only, given as song:ID. Browse an album or a playlist to see its songs.")
        return identifier

    def do_set_favorite(self, songs: list[str], favorite: bool = True) -> str:
        identifiers = [self._song(reference) for reference in songs]
        for identifier in identifiers:
            self.server.ask("getSong", ("id", identifier))
        self.server.change("star" if favorite else "unstar", *(("id", identifier) for identifier in identifiers))
        self._refresh()
        return f"{count(len(identifiers))} {'added to' if favorite else 'taken out of'} the favorites."

    def _refresh(self) -> None:
        """An open app shows the change at once. The change itself is already made, so a failure here is no failure."""
        try:
            self.box.add({"do": "refresh"})
        except Failure:
            pass

    # The device

    def _request(self, music: list[str]) -> tuple[str, list[str]]:
        names, songs = [], []
        for reference in music:
            name, found = self.server.look_up(reference)
            if not found:
                raise Failure(f"{name or reference} has no songs.")
            names.append(name)
            songs += [song["id"] for song in found]
        return ", ".join(names[:5]) + (f" and {len(names) - 5} more" if len(names) > 5 else ""), songs

    def _call_app(self, device: str, action: str = "play") -> str | None:
        """What was done to start Backwater in case it is closed. Nil when nothing was."""
        notice = (CONTROLLED if action in CONTROLS else ASKED, LIFETIMES[action] if action in CONTROLS else LIFETIMES["play"])
        if device == "mac":
            if action in CONTROLS:
                # Where the app is closed nothing plays, and opening it would bring it to the front.
                return None
            app = next((app for app in APPS if app.exists()), None) if sys.platform == "darwin" else None
            if app and subprocess.run(["open", str(app)], capture_output=True, timeout=20).returncode == 0:
                return "Backwater was opened on this Mac"
        elif self.push:
            if not self.push.call([device], *notice):
                raise Failure(f"Backwater on the {DEVICE_NAMES[device]} has not said yet where Apple can reach it. Open it there once.")
            return f"the {DEVICE_NAMES[device]} was notified"
        elif self.notify:
            send_notification(self.notify, notice[0])
            return f"the {DEVICE_NAMES[device]} was notified"
        return None

    def do_play(self, music: list[str], when: str = "now", shuffle: bool = False, device: str | None = None, caller: str | None = None) -> str:
        device = device or self.server.device
        name, songs = self._request(music)
        before = self._saved_queue().get("changed")
        request = {"do": "play", "music": music, "when": when, "device": device}
        if shuffle:
            request["shuffle"] = True
        if caller:
            request["from"] = caller
        self.box.add(request)
        target, called, problem = DEVICE_NAMES[device], None, ""
        try:
            called = self._call_app(device)
        except Failure as error:
            problem = f" {error}"
        patience = self.patience_after_call if called else self.patience
        wanted, deadline = set(songs), time.monotonic() + patience
        while time.monotonic() < deadline:
            time.sleep(min(1.0, patience / 5))
            queue = self._saved_queue()
            playing = {queue.get("current")} if when == "now" else {song["id"] for song in as_list(queue.get("entry"))}
            if queue.get("changed") != before and str(queue.get("changedBy", "")).startswith(f"Backwater {target} ") and playing & wanted:
                return f"{name}: {'playing' if when == 'now' else 'in the queue'} on the {target}."
        if called:
            return (f"{name}: asked, and {called}, but it has not confirmed the music yet. If nothing plays soon, open Backwater there: "
                    "music that was asked for in the last two minutes starts by itself.")
        return (f"{name}: asked, but the {target} has not confirmed it yet. It starts as soon as Backwater notices while it is open or playing. "
                f"If Backwater is closed, it offers the music the next time it is opened.{problem}")

    def do_download(self, music: list[str], device: str | None = None, caller: str | None = None) -> str:
        device = device or self.server.device
        name, songs = self._request(music)
        request = {"do": "download", "music": music, "device": device}
        if caller:
            request["from"] = caller
        self.box.add(request)
        asked, problem = f"{name}, {count(len(songs))}: asked for on the {DEVICE_NAMES[device]}", ""
        try:
            called = self._call_app(device)
            if called:
                return f"{asked}, and {called}. The download begins as soon as Backwater notices."
        except Failure as error:
            problem = f" {error}"
        return f"{asked}. The download begins while Backwater is open or playing, or the next time it is opened.{problem}"

    def _control(self, action: str, device: str | None = None, caller: str | None = None) -> str:
        device = device or self.server.device
        request = {"do": action, "device": device}
        if caller:
            request["from"] = caller
        identifier = self.box.add(request)
        target, called, problem = DEVICE_NAMES[device], None, ""
        try:
            called = self._call_app(device, action)
        except Failure as error:
            problem = f" {error}"
        patience = self.patience_after_call if called else self.patience
        deadline = time.monotonic() + patience
        while time.monotonic() < deadline:
            time.sleep(min(1.0, patience / 5))
            answer = self.box.answer(identifier)
            if answer:
                return self._report(action, answer, target)
        asked = f"{action.capitalize()}: asked, and {called}, but it" if called else f"{action.capitalize()}: asked, but the {target}"
        begins = " iOS may not let the music begin until someone taps the notification." if called and action in ("resume", "next", "previous") else ""
        return (f"{asked} has not confirmed it.{begins} Backwater still does it if it notices within two minutes, and forgets it after that. "
                f"If Backwater is closed there, nothing plays.{problem}")

    def _report(self, action: str, answer: dict, target: str) -> str:
        """Says what the device did, which is not always what was asked."""
        state, remark = answer.get("state"), answer.get("remark")
        if remark == "empty":
            return f"The queue on the {target} is empty, so there was nothing to {'skip' if action in ('next', 'previous') else action}."
        if state == "stopped":
            return f"Stopped on the {target}. The queue there is empty."
        if state == "closed":
            done = f"The music on the {target} has stopped, and the queue there is empty."
            if remark == "quits":
                return f"{done} Backwater is closed." + ("" if target == "Mac" else " It may not notice the next request until someone opens it there.")
            if remark == "visible":
                reason = "an iPhone lets no app close itself" if target == "iPhone" else "something downloads or the car is connected"
                return f"{done} Backwater is still open there, because {reason}."
            return f"{done} Backwater rests in the background, which is as closed as it can make itself there. A notification can still wake it."
        try:
            song = describe_song(self.server.ask("getSong", ("id", answer["song"]))["song"])
        except (Failure, KeyError):
            song = "The song"
        if remark == "failed":
            return f"{song}: the {target} could not play it."
        first = {"last": f"There is no next song in the queue on the {target}. ", "first": f"There is no earlier song in the queue on the {target}. "}.get(remark, "")
        return first + {"paused": f"{song}: paused on the {target}.", "starting": f"{song}: loading on the {target}. It has not begun yet."}.get(
            state, f"{song}: playing on the {target}.")


def album_line(album: dict) -> str:
    facts = [clean(album.get("name")), clean(album.get("artist")), str(album.get("year") or ""), count(album.get("songCount", 0))]
    return f"album:{album['id']} — " + " · ".join(fact for fact in facts if fact)


def song_line(song: dict) -> str:
    length = int(song.get("duration") or 0)
    return f"song:{song['id']} — {describe_song(song)} · {length // 60}:{length % 60:02}"


def playlist_line(playlist: dict) -> str:
    return f"playlist:{playlist['id']} — {clean(playlist.get('name'))} · {count(playlist.get('songCount', 0))}"


def place(client) -> str:
    words = str(client or "an unknown app").split()
    return "Backwater on the " + " ".join(words[1:-1]) if words[0] == "Backwater" and len(words) > 2 else " ".join(words)


def check(arguments, rules: dict) -> None:
    """The part of JSON Schema that the tools above use."""
    if not isinstance(arguments, dict):
        raise Failure("The arguments must be an object.")
    properties = rules["properties"]
    for name in rules.get("required", []):
        if name not in arguments:
            raise Failure(f"\"{name}\" is missing.")
    for name, value in arguments.items():
        if name not in properties:
            raise Failure(f"\"{clean(name)[:40]}\" is unknown. Known are: {', '.join(properties) or 'none'}.")
        check_value(name, value, properties[name])


def check_value(name: str, value, rule: dict) -> None:
    kinds = {"string": str, "integer": int, "boolean": bool, "array": list}
    if not isinstance(value, kinds[rule["type"]]) or (rule["type"] == "integer" and isinstance(value, bool)):
        raise Failure(f"\"{name}\" must be of type {rule['type']}.")
    if "enum" in rule and value not in rule["enum"]:
        raise Failure(f"\"{name}\" must be one of: {', '.join(rule['enum'])}.")
    if rule["type"] == "integer" and not rule.get("minimum", value) <= value <= rule.get("maximum", value):
        raise Failure(f"\"{name}\" must be between {rule['minimum']} and {rule['maximum']}.")
    if rule["type"] == "string" and not rule.get("minLength", 0) <= len(value.strip()) <= rule.get("maxLength", 500):
        raise Failure(f"\"{name}\" is empty or too long.")
    if rule["type"] == "array":
        if not rule.get("minItems", 0) <= len(value) <= rule.get("maxItems", len(value)):
            raise Failure(f"\"{name}\" takes 1 to {rule['maxItems']} entries. For more, make a playlist and use that.")
        for entry in value:
            check_value(name, entry, rule["items"])


# --- Protocol -----------------------------------------------------------------------------------------------


class ProtocolError(Exception):
    def __init__(self, code: int, message: str, data=None):
        super().__init__(message)
        self.code, self.data = code, data


class Protocol:
    """MCP without a transport. Knows the current revision and the older ones that begin with a handshake."""

    def __init__(self, tools=None, name: str | None = None):
        self._tools = tools
        self._name = name
        self._client: str | None = None
        self._lock = threading.Lock()

    def tools(self) -> Tools:
        # Signing in may come after the start, and an assistant should be told what is missing.
        with self._lock:
            if self._tools is None:
                settings = load_settings()
                server = Navidrome(settings)
                self._tools = Tools(server, settings.get("notify"), push_service(settings, server))
            return self._tools

    def answer(self, message) -> dict | None:
        """The answer to one message, or nothing for a notification."""
        if not isinstance(message, dict) or message.get("jsonrpc") != "2.0" or not isinstance(message.get("method"), str):
            if isinstance(message, dict) and "method" not in message and ("result" in message or "error" in message):
                return None
            return failure(None, -32600, "Invalid request")
        if "id" not in message:
            return None
        try:
            return {"jsonrpc": "2.0", "id": message["id"], "result": self._result(message["method"], message.get("params") or {})}
        except ProtocolError as error:
            return failure(message["id"], error.code, str(error), error.data)
        except Exception as error:  # noqa: BLE001 - one bad request must not end the server
            print(f"{type(error).__name__} while answering {message['method']}", file=sys.stderr)
            return failure(message["id"], -32603, "Internal error")

    def _result(self, method: str, params) -> dict:
        if not isinstance(params, dict):
            raise ProtocolError(-32602, "Parameters must be an object")
        meta = params.get("_meta") if isinstance(params.get("_meta"), dict) else {}
        version = meta.get(META + "protocolVersion")
        if version is None:
            return self._legacy_result(method, params)
        if version != MODERN:
            raise ProtocolError(-32022, "Unsupported protocol version", {"supported": [MODERN, *LEGACY], "requested": version})
        if not isinstance(meta.get(META + "clientCapabilities"), dict):
            raise ProtocolError(-32602, f"{META}clientCapabilities is missing")
        if method == "server/discover":
            result = {"supportedVersions": [MODERN, *LEGACY], "capabilities": {"tools": {}}, "instructions": INSTRUCTIONS, "ttlMs": 3_600_000, "cacheScope": "public"}
        elif method == "tools/list":
            result = {"tools": TOOLS, "ttlMs": 3_600_000, "cacheScope": "public"}
        elif method == "tools/call":
            result = self._call(params, client_name(meta.get(META + "clientInfo")))
        else:
            raise ProtocolError(-32601, f"Method not found: {method}")
        return {"resultType": "complete", **result, "_meta": {META + "serverInfo": SERVER_INFO}}

    def _legacy_result(self, method: str, params: dict) -> dict:
        if method == "initialize":
            self._client = client_name(params.get("clientInfo"))
            asked = params.get("protocolVersion")
            return {"protocolVersion": asked if asked in LEGACY else LEGACY[0], "capabilities": {"tools": {"listChanged": False}},
                    "serverInfo": SERVER_INFO, "instructions": INSTRUCTIONS}
        if method == "ping":
            return {}
        if method == "tools/list":
            return {"tools": TOOLS}
        if method == "tools/call":
            return self._call(params, self._client)
        if method == "server/discover":
            raise ProtocolError(-32602, f"{META}protocolVersion is missing")
        raise ProtocolError(-32601, f"Method not found: {method}")

    def _call(self, params: dict, caller: str | None) -> dict:
        name = params.get("name")
        if name not in [tool["name"] for tool in TOOLS]:
            raise ProtocolError(-32602, f"Unknown tool: {clean(name)[:80]}")
        try:
            text, failed = self.tools().call(name, params.get("arguments") or {}, self._name or caller), False
        except Failure as error:
            text, failed = str(error), True
        return {"content": [{"type": "text", "text": text}], "isError": failed}


def client_name(info) -> str | None:
    if not isinstance(info, dict):
        return None
    return clean(info.get("title") or info.get("name"))[:40] or None


def failure(identifier, code: int, message: str, data=None) -> dict:
    error = {"code": code, "message": message}
    if data is not None:
        error["data"] = data
    return {"jsonrpc": "2.0", "id": identifier, "error": error}


def encode(message: dict) -> bytes:
    return json.dumps(message, ensure_ascii=False, separators=(",", ":")).encode("utf-8")


def parse(data: bytes):
    try:
        return json.loads(data.decode("utf-8")), None
    except ValueError:
        return None, failure(None, -32700, "Parse error")


def serve_stdio(protocol: Protocol, source, target) -> None:
    for line in source:
        if not line.strip():
            continue
        message, problem = parse(line)
        answer = problem or protocol.answer(message)
        if answer is not None:
            target.write(encode(answer) + b"\n")
            target.flush()


class HTTPServer(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, address, protocol: Protocol, key: str, origins=()):
        super().__init__(address, HTTPHandler)
        self.protocol, self.key, self.origins = protocol, key.encode(), set(origins)


class HTTPHandler(BaseHTTPRequestHandler):
    server: HTTPServer
    server_version = f"Backwater-MCP/{VERSION}"
    sys_version = ""
    protocol_version = "HTTP/1.1"
    timeout = 30
    largest = 1_000_000

    def log_message(self, *_):
        pass

    def _send(self, status: int, body: dict | None = None, **headers) -> None:
        data = encode(body) if body is not None else b""
        self.send_response(status)
        for name, value in headers.items():
            self.send_header(name.replace("_", "-"), value)
        if data:
            self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _refuse(self, status: int, message: str, **headers) -> None:
        # The body was not read, so the connection cannot be used again.
        self.close_connection = True
        self._send(status, {"error": message}, Connection="close", **headers)

    def _not_allowed(self) -> None:
        self._refuse(405, "Use POST", Allow="POST")

    do_GET = do_DELETE = do_PUT = _not_allowed

    def do_POST(self) -> None:
        origin = self.headers.get("Origin")
        if origin and origin not in self.server.origins:
            return self._refuse(403, "This origin is not allowed")
        kind, _, key = self.headers.get("Authorization", "").partition(" ")
        if kind.lower() != "bearer" or not hmac.compare_digest(key.strip().encode(), self.server.key):
            return self._refuse(401, "The access key is missing or wrong", WWW_Authenticate="Bearer")
        if self.path.split("?")[0].rstrip("/") != "/mcp":
            return self._refuse(404, "The address ends in /mcp")
        try:
            length = int(self.headers.get("Content-Length", ""))
        except ValueError:
            return self._refuse(411, "The length is missing")
        if not 0 <= length <= self.largest:
            return self._refuse(413, "The request is too large")
        message, problem = parse(self.rfile.read(length))
        problem = problem or self._mismatch(message)
        if problem:
            return self._send(400, problem)
        answer = self.server.protocol.answer(message)
        if answer is None:
            return self._send(202)
        self._send(self._status(answer) if self.headers.get("MCP-Protocol-Version") not in (None, *LEGACY) else 200, answer)

    @staticmethod
    def _status(answer: dict) -> int:
        error = answer.get("error", {})
        if error.get("code") == -32601:
            return 404
        is_unclear = error.get("code") in (-32600, -32022) or str(error.get("message")).startswith(META)
        return 400 if is_unclear else 200

    def _mismatch(self, message) -> dict | None:
        """The headers repeat what the message says, so a gateway can trust them. Older clients send fewer."""
        if not isinstance(message, dict) or "id" not in message:
            return None
        version = self.headers.get("MCP-Protocol-Version")
        params = message.get("params") if isinstance(message.get("params"), dict) else {}
        meta = params.get("_meta") if isinstance(params.get("_meta"), dict) else {}
        said = meta.get(META + "protocolVersion")
        if version in (None, *LEGACY) and said is None:
            return None
        if version != said:
            return failure(message["id"], -32020, "MCP-Protocol-Version does not match the message")
        if self.headers.get("Mcp-Method") != message.get("method"):
            return failure(message["id"], -32020, "Mcp-Method does not match the message")
        if message.get("method") == "tools/call" and self.headers.get("Mcp-Name") != params.get("name"):
            return failure(message["id"], -32020, "Mcp-Name does not match the message")
        return None


# --- Command line -------------------------------------------------------------------------------------------


def sign_in(options) -> None:
    urls = [address(text) for text in options.url]
    password = sys.stdin.readline().rstrip("\n") if options.password_stdin else getpass.getpass("Password: ")
    if not password:
        raise Failure("The password is empty.")
    # The password itself is not kept. This is what Subsonic servers accept in its place.
    salt = secrets.token_hex(12)
    settings = {"urls": urls, "user": options.user, "salt": salt, "token": hashlib.md5((password + salt).encode()).hexdigest(), "device": options.device}
    try:
        former = load_settings()
    except Failure:
        former = {}
    settings.update({name: former[name] for name in ("headers", "http_key", "notify", "apns") if name in former})
    server = Navidrome(settings)
    server.ask("ping")
    try:
        RequestBox(server, (settings.get("apns") or {}).get("style")).prepare()
    except Failure as error:
        print(f"Playing and downloading will not work yet. {error}", file=sys.stderr)
    print(f"Signed in as {options.user}. Saved in {save_settings(settings)}")


def set_up_notifications(options) -> None:
    settings = load_settings()
    if options.off:
        end_push(settings)
        settings.pop("notify", None)
        save_settings(settings)
        return print("Notifications are off.")
    given = {name: value for name, value in (("key_path", options.apns_key), ("key_id", options.key_id), ("team_id", options.team_id),
                                             ("topic", options.topic), ("style", options.style)) if value}
    if options.url and given:
        raise Failure("Notifications go either to an address or through Apple, not both.")
    if given or (settings.get("apns") and not options.url):
        return set_up_push(settings, given)
    target = dict(settings.get("notify") or {})
    if options.url:
        target = {"url": address(options.url)}
    elif not target:
        # Everybody who knows the name of a topic can read and write it, so it has to be hard to guess.
        target = {"url": f"https://ntfy.sh/backwater-{secrets.token_urlsafe(15)}"}
    send_notification(target)
    end_push(settings)
    save_settings({**settings, "notify": target})
    print(f"A first notification went to {target['url']}. From now on every request to play or download sends one.")


def set_up_push(settings: dict, given: dict) -> None:
    if "key_path" in given:
        given["key_path"] = str(Path(given["key_path"]).expanduser().absolute())
    push = {"topic": APP_ID, "style": PUSH_STYLES[0], **(settings.get("apns") or {}), **given}
    missing = [option for name, option in (("key_path", "--apns-key"), ("key_id", "--key-id"), ("team_id", "--team-id")) if not push.get(name)]
    if missing:
        raise Failure(f"Apple's push service also needs {' and '.join(missing)}.")
    service = push_service({"apns": push}, Navidrome(settings))
    environments = service.check()
    reached = service.call(DEVICES)
    service.box.set_push(push["style"])
    settings.pop("notify", None)
    save_settings({**settings, "apns": push})
    print((f"A first notification went to the {' and the '.join(DEVICE_NAMES[kind] for kind in reached)}. " if reached else
           "Saved, but no device can be notified yet. Open Backwater on it once, where it reaches the server without a gate that blocks bookmarks. ")
          + "From now on every request to play or download sends one.")
    if "production" not in environments:
        print("Apple accepts this key only for apps that were started from Xcode, not from TestFlight or the App Store.", file=sys.stderr)


def end_push(settings: dict) -> None:
    if not settings.pop("apns", None):
        return
    settings_path().with_name("apns-token.json").unlink(missing_ok=True)
    try:
        RequestBox(Navidrome(settings)).set_push("off")
    except Failure as error:
        print(f"The devices are still noted on the music server. {error}", file=sys.stderr)


def serve_http(options) -> None:
    settings = load_settings()
    if not settings.get("http_key"):
        settings["http_key"] = secrets.token_urlsafe(32)
        print(f"Made an access key. It is \"http_key\" in {save_settings(settings)}", file=sys.stderr)
    server = HTTPServer((options.host, options.port), Protocol(name=options.name), settings["http_key"], options.allow_origin)
    print(f"Listening on http://{options.host}:{options.port}/mcp", file=sys.stderr)
    server.serve_forever()


def main(arguments: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="MCP server for Backwater and Navidrome")
    parser.add_argument("--version", action="version", version=VERSION)
    parser.add_argument("--name", help="how the app calls the assistant, instead of the name it gives itself")
    commands = parser.add_subparsers(dest="command")
    login = commands.add_parser("login", help="sign in to the music server")
    login.add_argument("--url", action="append", required=True, help="address of the server; give it again for a second address, the one at home first")
    login.add_argument("--user", required=True)
    login.add_argument("--device", choices=DEVICES, default="iphone", help="where music plays when nothing else is said")
    login.add_argument("--password-stdin", action="store_true", help="read the password from standard input")
    notify = commands.add_parser("notify", help="send a notification with every request, which wakes the closed app; without options it sends one to try it")
    notify.add_argument("--apns-key", metavar="FILE", help="send it through Apple with this .p8 key, which has to belong to the team that signed the app")
    notify.add_argument("--key-id", help="the ID of that key")
    notify.add_argument("--team-id", help="the ID of the team")
    notify.add_argument("--topic", help=f"the bundle ID of the app, if it is not {APP_ID}")
    notify.add_argument("--style", choices=PUSH_STYLES, help="show a short text, which is usual, or nothing at all")
    notify.add_argument("--url", help="send it to this address instead, for example your own ntfy server; without any option a new topic on ntfy.sh is used")
    notify.add_argument("--off", action="store_true", help="send no more notifications")
    http = commands.add_parser("http", help="answer over HTTP instead of standard input")
    http.add_argument("--host", default="127.0.0.1")
    http.add_argument("--port", type=int, default=8765)
    http.add_argument("--allow-origin", action="append", default=[], help="a web page that may call this server")
    options = parser.parse_args(arguments)
    try:
        if options.command == "login":
            sign_in(options)
        elif options.command == "notify":
            set_up_notifications(options)
        elif options.command == "http":
            serve_http(options)
        else:
            serve_stdio(Protocol(name=options.name), sys.stdin.buffer, sys.stdout.buffer)
    except Failure as error:
        print(error, file=sys.stderr)
        return 1
    except (KeyboardInterrupt, BrokenPipeError):
        pass
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
