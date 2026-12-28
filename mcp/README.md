# Backwater MCP server

This server lets an assistant work with the music on your own Navidrome server, and play or
download it in Backwater on your iPhone, iPad or Mac. It is one file, needs Python 3.9 or later
and nothing else, and speaks the [Model Context Protocol](https://modelcontextprotocol.io).

You can say things like:

- "Play Kind of Blue on my iPhone."
- "Play this album after the current song."
- "Pause." "Next song." "Stop the music." "Close Backwater."
- "Download everything by Nina Simone."
- "Make a playlist with the quiet songs of these two albums."
- "Add the first song of this album to my favorites."

## Start

**1. Get the file**, on any computer that reaches your music server:

```sh
curl -O https://raw.githubusercontent.com/Renzodef/backwater/main/mcp/backwater_mcp.py
```

**2. Sign in once**, with the same account as in the app. The command asks for the password and
keeps only a salted token made from it:

```sh
python3 backwater_mcp.py login --url https://music.example.org --user me
```

**3. Connect your assistant.** Use the full path of the file. For Claude Code:

```sh
claude mcp add --scope user backwater -- python3 /path/to/backwater_mcp.py
```

For Codex:

```sh
codex mcp add backwater -- python3 /path/to/backwater_mcp.py
```

Most others take an entry like this in their settings:

```json
{
  "mcpServers": {
    "backwater": {
      "command": "python3",
      "args": ["/path/to/backwater_mcp.py"]
    }
  }
}
```

**4. Try it.** Ask: "Search my music for an album, and tell me what you found."

Is the assistant on another computer, or in the cloud? See
[Run it on a computer that is always on](../docs/assistants.md#run-it-on-a-computer-that-is-always-on).

## Tools

| Tool | What it does |
| --- | --- |
| `search` | Finds artists, albums, songs and playlists by name |
| `browse` | Lists the songs of an album, a playlist or the favorites, or the albums of an artist |
| `playlists` | Lists your playlists |
| `create_playlist` | Makes a playlist, with songs or empty |
| `add_to_playlist`, `remove_from_playlist` | Changes a playlist |
| `set_favorite` | Adds a heart to songs, or takes it away |
| `play` | Plays now, after this song or at the end of the queue, shuffled if you like |
| `pause`, `resume` | Pauses the music, and goes on from the same place |
| `next`, `previous` | Plays the next song of the queue, or the one before |
| `stop` | Stops the music and empties the queue on the device |
| `close` | Does the same and [closes Backwater](../docs/assistants.md#stop-or-close). An iPhone lets no app close itself, so there it only goes to sleep |
| `download` | Keeps an artist, an album, a playlist or a song on the device |
| `status` | Says what was saved as the last queue, and which requests are waiting |

Every search result starts with a reference, such as `album:ID` or `song:ID`. The other tools take
these references, and `favorites` stands for your favorite songs. The server cannot delete a playlist or
change your files.

`play`, `download` and the controls take a `device`: `iphone`, `ipad` or `mac`. Without one, the device from
the sign-in is meant, which is the iPhone unless you chose another.

The answer says whether the device did it. "Asked, but not confirmed" means that nobody knows. A control that the app
notices only after two minutes is forgotten. [Control the music](../docs/assistants.md#control-the-music) has the rules.

`play`, `download` and the controls need a version of Backwater after 1.1.0, and a music server that keeps
bookmarks. The other tools work without the app.

## Commands

| Command | What it is for |
| --- | --- |
| `login --url … --user …` | Signs in. Repeat `--url` for a second address, and add `--device ipad` or `--device mac` if the iPhone is not the usual one |
| `notify` | [Starts Backwater when it is closed](../docs/assistants.md#start-backwater-when-it-is-closed), with a notification through Apple or another service |
| `http --port 8765` | Answers at an address instead of standard input |
| `--name NAME` | How Backwater calls the assistant |

When Apple delivers the notification, [this shortcut](https://github.com/Renzodef/backwater/raw/main/docs/Backwater%20Assistant.shortcut)
starts the music without a tap. It needs iOS 27, and its automation has to be
[switched on](../docs/assistants.md#notifications-through-apple) once.

To update, get the file again. Your sign-in stays in `~/.config/backwater-mcp/config.json`.

The [guide to assistants](../docs/assistants.md) explains the rest: how a request reaches the
app, what stays private, and what to do when something does not work. The tests run with
`python3 -m unittest discover mcp`.
