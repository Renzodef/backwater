# Assistants

An assistant such as Claude, Codex or Muse can work with your music: "download this
album", "make a playlist with the quiet songs of these two albums", "play this". There
are two ways, and you can use both.

- **On the device**, Siri and the Shortcuts app have actions that work without
  anything else. See [Siri and Shortcuts](using-backwater.md#siri-and-shortcuts).
- **From anywhere else**, the small server in the folder [`mcp`](../mcp) connects an
  assistant to your music. It speaks the
  [Model Context Protocol](https://modelcontextprotocol.io), or MCP. This page is about that one.

Playing and downloading need a version of Backwater after 1.1.0, and so do most of the actions
for Siri and Shortcuts. Searching, playlists and favorites work without the app.

## Set it up

The server is one file. It needs Python 3.9 or later and nothing else, on any computer
that reaches your Navidrome server. Sign in once:

```sh
python3 mcp/backwater_mcp.py login --url http://192.168.1.20:4533 --url https://music.example.org --user me
```

It asks for the password, and keeps only a salted token made from it, in
`~/.config/backwater-mcp/config.json`, which nobody else on the computer can read. Several addresses are
tried in the order you give them. Use the same account as in the app.

When you say "play this" without naming a device, the iPhone is meant. Add
`--device ipad` or `--device mac` to change that.

Then tell your assistant to start the server. Most of them take an entry like this:

```json
{
  "mcpServers": {
    "backwater": {
      "command": "python3",
      "args": ["/path/to/backwater/mcp/backwater_mcp.py"]
    }
  }
}
```

An assistant that runs somewhere else can start the same command over SSH. One that only
takes an address needs `python3 mcp/backwater_mcp.py http --port 8765`, which answers at
`http://127.0.0.1:8765/mcp` and asks for the key that its first start writes into the
configuration file. It listens on your own computer only. To reach it from outside,
put it behind something that encrypts the connection, such as Tailscale or a reverse
proxy with HTTPS, and keep the key secret: whoever has it can change your playlists.

## Start Backwater when it is closed

Without this step a closed Backwater waits until you open it. With it, "play this" works
while the iPhone lies locked on the table. It needs iOS 27, because the Shortcuts app can
answer a notification since that version, and a free app that receives notifications. This
example uses [ntfy](https://ntfy.sh), which is open source and needs no account.

1. On the computer with the server, run `python3 mcp/backwater_mcp.py notify`. It makes a topic with a
   random name on ntfy.sh, sends a first notification there and prints the address.
2. On the iPhone, install the ntfy app, allow its notifications and subscribe to that topic.
3. In the Shortcuts app, make a new shortcut. Add the automation **Notification** and choose
   ntfy as the app. Then add the action **Do what an assistant asked** from Backwater. That is all of it.
4. Ask your assistant to play something. The first time, iOS may ask whether the shortcut may
   use Backwater.

In our trials the music began about ten seconds after the request, with Backwater closed and the
iPhone locked. The notification makes no sound. On an older iOS there is no such automation, but
a tap on the notification opens Backwater, and the music starts.

The notification only says "Backwater: An assistant asked for music". The names of the music
stay between your server and your devices. Whoever knows the name of the topic can send
notifications to it, and all that does is make Backwater look at your own server.

To use your own ntfy server or another service that accepts a `POST`, add `--url`. A service that
wants a key can get it from `"notify": {"url": "…", "headers": {"Authorization": "…"}}` in the configuration
file. `notify --off` ends it.

On a Mac nothing has to be set up. When the server runs on the same Mac and the music
is meant for it, the server opens Backwater.

## What it can do

| Tool | What it does |
| --- | --- |
| `search`, `browse`, `playlists` | Finds artists, albums, songs and playlists, and shows what is in them |
| `create_playlist`, `add_to_playlist`, `remove_from_playlist` | Changes playlists on your server, at once |
| `set_favorite` | Adds a heart to songs, or takes it away |
| `play` | Plays on your device, now, after this song or at the end of the queue |
| `download` | Keeps an artist, an album, a playlist or a song on your device |
| `status` | Says what was saved as the last queue, and which requests are waiting |

It cannot delete a playlist or change your files.

## How a request reaches the app

An app on an iPhone cannot be started from outside directly. So the request waits on your own
server until Backwater looks:

- **Backwater is open, or plays in the background or in the car.** It looks every few
  seconds, and the music starts almost at once.
- **Backwater is closed, and you set up the notification above.** The automation starts it in the
  background, and it does what was asked.
- **Backwater is closed without it.** A download starts the next time you open it. Music that you
  asked for in the last two minutes starts then too. Older music is offered above the search field,
  with the name of the assistant, and you decide. After a day it is forgotten.

Playlists and favorites do not wait for the app, because they live on the server.

The requests are in the comment of a bookmark, which Navidrome keeps for your account
alone. Backwater and the Navidrome website do not show it. An app with a page for
bookmarks would show one song there. Remove that bookmark to stop everything: Backwater
then goes back to looking only now and then.

On the public demo server Backwater ignores requests, because everybody there shares one
account.

## When something does not work

- **"asked, but the iPhone has not confirmed it yet"**: Backwater is closed, or it is signed in
  with another account or on another server.
- **"the iPhone was notified, but it has not confirmed the music yet"**: look whether the
  notification arrived. If it did, open the shortcut, and check under Details and Privacy that it may run while the
  iPhone is locked and may use Backwater.
- **"not permitted"**: something in front of your server blocks the call. Playing
  and downloading need `createBookmark` and `getBookmarks`.
- **"does not keep bookmarks"**: the server accepts bookmarks but drops them. Someone who
  manages it has to turn them on for your account.
- **An assistant chooses the wrong album**: ask it to search first and tell you what it found.
