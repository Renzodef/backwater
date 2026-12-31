<p align="center">
  <img src="docs/assets/icon.png" width="112" alt="Backwater icon: four wave lines on a dark square, one of them sea green">
</p>

<h1 align="center">Backwater</h1>

<p align="center">
  <strong>A quiet music player for your own Navidrome server, on iPhone, iPad, Mac, Apple Watch and CarPlay.</strong>
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/Renzodef/backwater" alt="License: MIT"></a>
  <img src="https://img.shields.io/badge/platforms-iOS%2026%20%C2%B7%20iPadOS%2026%20%C2%B7%20macOS%2026%20%C2%B7%20watchOS%2026-informational" alt="Platforms: iOS 26, iPadOS 26, macOS 26, watchOS 26">
  <img src="https://img.shields.io/badge/server-Navidrome-0f6e62" alt="Server: Navidrome">
</p>

Backwater plays the music you keep on a [Navidrome](https://www.navidrome.org)
server. It browses your artists and albums, plays in the background, shows
lyrics line by line, keeps albums on the device for when you are offline, and
follows you into the car. It is one native app for every Apple screen you own,
with no account, no analytics and no service in the middle.

<p align="center">
  <img src="docs/assets/screenshots/overview.png" width="880" alt="Four iPhone screens: the library, an album in dark mode, the player and synced lyrics">
</p>
<p align="center">
  <img src="docs/assets/screenshots/library.png" width="880" alt="Four iPhone screens: a wall of covers divided by month, search results, albums sorted by year and an artist page">
</p>
<p align="center"><sub>An invented catalogue, generated for the documentation. <a href="docs/screenshots.md">More screenshots</a>.</sub></p>

- **Your server, two ways in.** Connect over HTTPS from anywhere and add a
  second address for your home network. Backwater tries the home address first,
  so playback stays on your own network when you are there. Several servers, and
  servers behind Cloudflare Access, work too.
- **One screen, no tabs.** Your albums, artists and playlists, with search always
  at the bottom. When your server keeps a play history, what you play most sits on
  top. Pinch to go from a few large covers to a wall of them, divided by month.
- **Quick to find your way.** Dots at the edge of a long list take you to a letter, a year
  or a month. Three filters, for what is downloaded, never played or not heard lately,
  work with search and with every order.
- **Playback that keeps going.** Background audio, lock screen and Control
  Center controls, AirPlay, a queue you can edit, shuffle, repeat and a sleep
  timer. The next songs are fetched ahead, so a tunnel does not stop the music. When
  the queue ends, similar music follows, or start a radio from any song.
- **No gaps, and your sound.** One song runs into the next at the exact sample, so a
  live album stays in one piece. A ten-band equalizer and even volume are there if
  you want them.
- **Start here, go on there.** Pause on the iPhone and the Mac offers to continue
  from the same second. The queue travels through your own server.
- **Siri, a widget and Apple Watch.** Ask Siri for an artist, start the music from
  the Home Screen, or leave the iPhone at home with an album on your wrist.
- **Ask an assistant.** Siri and Shortcuts can play, download and make playlists. A small
  [MCP server](docs/assistants.md) lets other assistants do the same from anywhere, even
  when Backwater is closed.
- **Lyrics that follow the song.** Synced lyrics scroll line by line, or fill word by
  word, when your server has timings. Tap a line to jump to it, and adjust the timing if your
  headphones or your car run late.
- **Stars for popular songs.** If you like, a small star marks the songs of an
  album that people play most, with open data from ListenBrainz.
- **Offline when you need it.** Download albums, only their popular songs,
  playlists or single songs, or keep your favorites on the device automatically.
  When the server is out of reach the app shows what is on the device.
- **Playlists and favorites live on the server.** Songs with a heart are always the
  first playlist. Every device and every other Navidrome client sees the same
  thing.
- **CarPlay.** One page with your library, playlists and favorites, search by
  voice, and a queue you can edit in the car.
- **Its own look.** Ink and paper colours, serif titles, one sea-green accent
  and artwork that tints the page. It does not try to look like another player.
- **In your language.** English and Italian, following the system language.

## Why "Backwater"

A backwater is a stretch of still water beside a river, out of reach of the
main stream. Your library is the same: it sits on your own server, away from
the big streaming services, and it is quiet there. The name also says what the
app tries to be, which is calm, and a little out of the way.

## Status

Backwater is new. It builds, passes its tests and plays from a real Navidrome
server, on an iPhone and in a car with CarPlay, but it has spent little time on
real devices. Siri, the widget and the watch app are the newest parts and the least
tried. Expect rough edges, and please report what you find.

Backwater for iPhone and iPad is free on the [App Store](https://apps.apple.com/app/id6850771382). The version there is 1.0. This page
describes 1.1, which you can build yourself. The Mac app is not on the App Store.

## Quick start

To build it you need a Mac with Xcode 27 or later, and a Navidrome server.

```sh
git clone https://github.com/Renzodef/backwater.git
cd backwater
open Backwater.xcodeproj
```

Choose the `Backwater` scheme, pick your iPhone, iPad or "My Mac", set your own
team under Signing & Capabilities, and run. On the first screen type the
address of your server, your username and your password.

No server at hand? Tap **Try the public demo server** on the first screen.

## Android, Windows and Linux

There is also a Backwater for Android phones, Windows and Linux, made from one
Kotlin project in the folder [`multiplatform`](multiplatform). It has the same
screens, songs without gaps, the equalizer, lyrics and downloads. Get the
[test version](https://github.com/Renzodef/backwater/releases/tag/multiplatform-v1.2.0),
and read [this page](docs/multiplatform.md) for what is missing and how to build it.

## Documentation

| Guide | What it covers |
| --- | --- |
| [Getting started](docs/getting-started.md) | Connecting to your server, the home network address, the demo server, signing out |
| [Using Backwater](docs/using-backwater.md) | The library, play history, zoom, filters, search, playlists, the player, lyrics, downloads, the shared queue, Siri, the widget, Apple Watch, settings, the Mac app |
| [Assistants](docs/assistants.md) | Siri, Shortcuts and the MCP server: setup, tools, and how a request reaches the app |
| [MCP server](mcp/README.md) | The short version: get the file, sign in, connect an assistant |
| [CarPlay](docs/carplay.md) | What you get in the car, the Apple entitlement, and why lyrics are a build option |
| [Development](docs/development.md) | Project layout, building, tests, the screenshot tool, translations, build settings |
| [Design notes](docs/design.md) | The visual language and the reasons behind it |
| [Screenshots](docs/screenshots.md) | More screens |
| [FAQ](docs/faq.md) | Common questions |
| [Support](docs/support.md) | Where to ask for help |
| [Privacy policy](docs/privacy.md) | What stays on your device and what leaves it |

## FAQ

**Which servers does it work with?**
Navidrome. Backwater speaks the Subsonic API with the OpenSubsonic extensions,
so other servers that implement them may work, but only Navidrome is tested.

**Does it send anything to anyone?**
Only to the server you type in. There is no analytics and no account. If you turn
on the stars for popular songs, it also asks ListenBrainz, and sometimes
MusicBrainz, about the albums you open or download. A tap on the link to Rate Your Music
asks MusicBrainz for the right page. Your password is never stored: the app keeps a salted token in
the keychain.

**Where are my playlists and favorites kept?**
On your Navidrome server. Backwater keeps no private copy, so other clients
see the same playlists and the same hearts.

**Why does it not show up in my car?**
CarPlay audio apps need an entitlement that Apple grants to each developer
account. See [CarPlay](docs/carplay.md).

**Can I see lyrics on CarPlay?**
Only in a build you make for yourself. Apple's CarPlay guidelines do not allow
lyrics on the car screen, so that screen is behind a build option.

More in the [FAQ](docs/faq.md).

## Contributing

Bug reports and ideas are welcome in the
[issues](https://github.com/Renzodef/backwater/issues). If you send a pull
request, run the checks in [Development](docs/development.md) first and add an
Italian translation for every new string.

## License

Backwater is free software released under the [MIT License](LICENSE).
It is not affiliated with Navidrome or Rate Your Music.
