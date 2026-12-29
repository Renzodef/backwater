# Assistants

An assistant such as Claude, Codex or Muse can work with your music: "download this
album", "make a playlist with the quiet songs of these two albums", "play this", "stop the music". There
are two ways, and you can use both.

- **On the device**, Siri and the Shortcuts app have actions that work without
  anything else. See [Siri and Shortcuts](using-backwater.md#siri-and-shortcuts).
- **From anywhere else**, the small server in the folder [`mcp`](../mcp) connects an
  assistant to your music. It speaks the
  [Model Context Protocol](https://modelcontextprotocol.io), or MCP. This page is about that one.

Playing, downloading and controlling the music need a version of Backwater after 1.1.0, and so do most of
the actions for Siri and Shortcuts. Searching, playlists and favorites work without the app.

## Set it up

The server is one file, and [its own page](../mcp/README.md) has the short version of these steps.
It needs Python 3.9 or later and nothing else, on any computer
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

An assistant that only takes an address needs `python3 mcp/backwater_mcp.py http --port 8765`, which answers at
`http://127.0.0.1:8765/mcp` and asks for the key that its first start writes into the
configuration file. It listens on your own computer only. To reach it from outside,
put it behind something that encrypts the connection, such as Tailscale or a reverse
proxy with HTTPS, and keep the key secret: whoever has it can change your playlists.

## Run it on a computer that is always on

An assistant on your phone or in the cloud needs the server to be there at any time. A Raspberry Pi
or the computer that runs Navidrome is a good place for it, because it is always on and
reaches your music at its home address.

1. Copy `backwater_mcp.py` to that computer, and sign in there with `login` as above.
2. Let the assistant start it over SSH. The two talk through that connection, so no other
   port has to be open:

```json
{
  "mcpServers": {
    "backwater": {
      "command": "ssh",
      "args": ["-T", "-o", "BatchMode=yes", "me@raspberrypi", "python3 -u backwater_mcp.py"]
    }
  }
}
```

The assistant needs an SSH key without a passphrase that the computer accepts. Such a key opens everything
that your account can do there. To allow the music server alone, write this in front of the
key in `~/.ssh/authorized_keys`:

```text
restrict,command="python3 -u backwater_mcp.py" ssh-ed25519 AAAA…
```

## Start Backwater when it is closed

Without this step a closed Backwater waits until you open it. With it, a notification wakes the app.
There are two ways to send one, and only one of them is used at a time:

- **[Through Apple](#notifications-through-apple)**, straight to Backwater. Apple accepts notifications only from
  the team that signed the app, so this is for people who
  [build Backwater themselves](development.md#notifications) with a paid developer account.
- **[Through another app](#notifications-through-another-app)**, such as ntfy. This works with every
  copy of Backwater, also the one from the App Store.

Either way the notification only says that an assistant asked for music, or controls it. The names of the music
stay between your server and your devices.

### Notifications through Apple

1. In your [Apple Developer account](https://developer.apple.com/account/resources/authkeys/list), create a key for the
   **Apple Push Notifications service**. TestFlight and the App Store need one for the production
   environment, an app started from Xcode one for the sandbox. Download the `.p8` file and note the key ID and
   your team ID.
2. Put the file on the computer with the server, and let nobody else read it:

   ```sh
   chmod 600 ~/.config/backwater-mcp/AuthKey.p8
   ```

3. Tell the server about it:

   ```sh
   python3 mcp/backwater_mcp.py notify --apns-key ~/.config/backwater-mcp/AuthKey.p8 --key-id ABC123DEFG --team-id DEF123GHIJ
   ```

   It checks the key with Apple before it keeps anything. The file stays where it is. This needs `openssl`, and
   a `curl` that speaks HTTP/2.
4. Open Backwater on the iPhone or iPad once, and allow notifications. The app now leaves its push token
   on your music server. If a filter in front of your public address allows only some calls, let `getBookmarks`,
   `createBookmark` and `deleteBookmark` through. The app then needs neither your home network nor a VPN.
5. Close Backwater by leaving it, and run `python3 mcp/backwater_mcp.py notify` to send a notification as a trial.
   While Backwater is open, iOS shows none, and the app looks at the server all the same.

There are two styles, and `notify --style` changes between them:

| Style | What happens |
| --- | --- |
| `alert` | The usual one. The notification can be seen, and wakes Backwater in the background too. A tap on it opens the app, and the music starts |
| `silent` | Nothing can be seen. iOS decides when it passes these on, and holds them back when there are many |

**iOS decides when a download runs.** Both styles hand it to iOS without opening Backwater, and it goes on
while Backwater is closed. iOS picks the moment for a download that begins this way, and can wait for Wi-Fi and a
charger. Open Backwater and the download goes on at once. If the device has too little space, what fits arrives
and the rest waits. Backwater shows that on the device, and the assistant does not hear of it.

**iOS also decides whether music may start.** It can refuse to let an app begin to play that only a
notification has woken. Backwater then leaves the request where it is and does not say that it plays. A tap on
the notification starts the music. After someone closed Backwater in the app switcher, iOS does not wake it at
all until it is opened again.

To start the music without a tap, let the Shortcuts app answer the notification. This shortcut has everything
in it:

1. On the iPhone or iPad, open **[Backwater Assistant.shortcut](https://github.com/Renzodef/backwater/raw/main/docs/Backwater%20Assistant.shortcut)**
   in Safari and tap **Download**. Open the file from the downloads and tap **Add Shortcut**. If the Shortcuts app
   opens without asking, go back to Safari and open the file once more.
2. iOS adds its automation switched off. In the shortcut, tap **Edit**, then the arrow next to **Backwater**, and
   switch on **Enabled**.

It needs iOS 27, the style `alert`, and a Backwater with the action **Do what an assistant asked**. The versions
in the App Store up to 1.1.0 do not have that action. The shortcut belongs to the app `app.backwater.music`. For
a build with an identifier of your own, make it by hand: follow step 3 of the next section and choose your
**Backwater** as the app there.

### Notifications through another app

"Play this" then works while the iPhone lies locked on the table. It needs iOS 27, because the Shortcuts app can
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

Whoever knows the name of the topic can send
notifications to it, and all that does is make Backwater look at your own server.

To use your own ntfy server or another service that accepts a `POST`, add `--url`. A service that
wants a key can get it from `"notify": {"url": "…", "headers": {"Authorization": "…"}}` in the configuration
file.

`notify --off` ends both ways, and forgets the devices.

On a Mac nothing has to be set up. When the server runs on the same Mac and the music
is meant for it, the server opens Backwater.

## What it can do

| Tool | What it does |
| --- | --- |
| `search`, `browse`, `playlists` | Finds artists, albums, songs and playlists, and shows what is in them |
| `create_playlist`, `add_to_playlist`, `remove_from_playlist` | Changes playlists on your server, at once |
| `set_favorite` | Adds a heart to songs, or takes it away |
| `play` | Plays on your device, now, after this song or at the end of the queue |
| `pause`, `resume` | Pauses the music, and goes on from the same place |
| `next`, `previous` | Plays the next song of the queue, or the one before |
| `stop` | Stops the music and empties the queue on your device |
| `close` | Stops the music, empties the queue and [closes Backwater](#stop-or-close) as far as the device allows |
| `download` | Keeps an artist, an album, a playlist or a song on your device |
| `status` | Says what was saved as the last queue, and which requests are waiting |

It cannot delete a playlist or change your files. `play`, `download` and the controls take a `device`: `iphone`, `ipad` or `mac`.

An assistant works best when it searches first. If it does not do that by itself, tell it once:

```text
Use the backwater tools for my music. Search first, then pass the reference that you
found, such as album:ID or song:ID, to the other tools. If more than one result fits, ask
me which one. If I name no device, use the iPhone. To control the music use pause, resume,
next, previous and stop. Use close only when I ask you to close the app. Tell me what the tool
answered: a request that was asked but not confirmed is not done.
```

### Control the music

A control answers with what the device did. "Paused on the iPhone" means that Backwater did it and said so.
"Asked, but … has not confirmed it" means that nobody knows. The app still does it when it notices within two
minutes, and forgets it after that, so a late pause never surprises you.

- `resume` needs music that was paused. After `stop` or `close` there is nothing to go on with, so use `play`.
- `next` and `previous` also begin to play when the music was paused. After the last song `next` changes nothing, and
  before the first one `previous` begins the same song again. The answer says so.
- `previous` always goes to the song before. The button in the app first goes back to the beginning
  of a song that has played for a few seconds.
- iOS decides whether music may start in the background, for `resume`, `next` and `previous` just as for `play`. When
  it refuses, the answer stays "not confirmed", and a tap on the notification starts the music.
- `stop`, `close` and a new `play` take back what was asked for the same device before and is still waiting.

### Stop or close

Use `stop` when the music should end. Backwater stays ready, and a later `play` reaches it as before.

`close` also goes back to the library, gives the sound back to other apps and ends everything that keeps the app awake.
What follows depends on the device:

| Device | What happens |
| --- | --- |
| iPhone | Apple lets no app close itself. In the background Backwater goes to sleep, and a notification can still wake it. On the screen it stays there, with nothing playing. Its card stays in the app switcher too, where only you can swipe it away |
| iPad | The window closes and leaves the app switcher. If it was on the screen, iPadOS ends the app as if you had done it, and may not wake it until you open it again |
| Mac | Backwater quits |

While something downloads, or while CarPlay is connected, Backwater does not end itself.

## How a request reaches the app

An app on an iPhone cannot be started from outside directly. So the request waits on your own
server until Backwater looks:

- **Backwater is open, or plays in the background or in the car.** It looks every few
  seconds, and the music starts almost at once. In the background it can take up to half a minute without a notification.
- **Backwater is closed, and you set up a notification.** It wakes the app in the
  background, and the app does what was asked, as far as iOS lets it.
- **Backwater is closed without it.** A download starts the next time you open it. Music that you
  asked for in the last two minutes starts then too. Older music is offered above the search field,
  with the name of the assistant, and you decide. After a day it is forgotten. A pause, a stop or
  another control is forgotten after two minutes.

Playlists and favorites do not wait for the app, because they live on the server.

The requests are in the comment of a bookmark, which Navidrome keeps for your account
alone. Backwater and the Navidrome website do not show it. An app with a page for
bookmarks would show one song there. Remove that bookmark to stop everything: Backwater
then goes back to looking only now and then.

A device answers a control in a bookmark of its own, with the last five answers. It holds what
happened and which song is the current one. The app removes it when you sign out.

With notifications through Apple there is one more bookmark for each device. It holds the push token, which is the
address where Apple reaches that copy of Backwater. The app leaves it only when your server asks for one,
writes it again when Apple gives it another token, and removes it when you sign out. The server
removes it when Apple says that the app is gone. Nobody can use a token without your key.

On the public demo server Backwater ignores requests, because everybody there shares one
account.

## When something does not work

- **"asked, but the iPhone has not confirmed it yet"**: Backwater is closed, or it is signed in
  with another account or on another server.
- **A control is never confirmed, although `play` works**: the Backwater on that device is too old for
  controls. It needs a version after 1.1.0.
- **"the iPhone was notified, but it has not confirmed the music yet"**: look whether the
  notification arrived. If it did, open the shortcut, and check under Details and Privacy that it may run while the
  iPhone is locked and may use Backwater.
- **"has not said yet where Apple can reach it"**: open Backwater on that device once. If that does not help, a filter in front
  of your server may block `createBookmark`, or the app is not a
  build with [push notifications](development.md#notifications).
- **"Apple did not take the notification"**: `BadDeviceToken` or `DeviceTokenNotForTopic` means that the app was
  signed by another team or under another name, which `--topic` sets. `InvalidProviderToken` means that the key, the key ID and
  the team ID do not belong together.
- **"not permitted"**: something in front of your server blocks the call. Playing
  and downloading need `createBookmark` and `getBookmarks`. Notifications through Apple need
  `deleteBookmark` too.
- **"does not keep bookmarks"**: the server accepts bookmarks but drops them. Someone who
  manages it has to turn them on for your account.
- **An assistant chooses the wrong album**: ask it to search first and tell you what it found.
