<img src="docs/preview/icon.png" width="96" alt="Risacca icon">

# Risacca

A quiet, elegant music player for your own [Navidrome](https://www.navidrome.org) server.
One codebase for iPhone, iPad, Mac and CarPlay.

![Home, album, now playing and lyrics](docs/preview/overview.png)

![Library, artists, artist page and search](docs/preview/library.png)

The screenshots use an invented catalogue that ships with the snapshot tool.

## What it does

- Connects to Navidrome over HTTPS, and to a second address on your home network when you are there.
- Browses artists and albums, with recently added, recently played, most played and random shelves.
- Plays in the background with lock screen, Control Center, AirPlay and headphone controls.
- Shows lyrics, synced line by line when the server has timings. Tap a line to jump there.
- Downloads albums, playlists and single songs for offline listening, with an offline mode.
- Sorts albums, artists and songs, and remembers the order you chose.
- Keeps favorites and playlists on the server, so every device sees the same thing.
- Runs on CarPlay with the library, playlists, favorites, downloads, the queue and playback controls.
- Speaks English and Italian.

## Requirements

- iOS 26, iPadOS 26 or macOS 26
- Xcode 27 or later to build
- A Navidrome server (any OpenSubsonic server should work; only Navidrome is tested)

## Build

```sh
git clone https://github.com/Renzodef/risacca.git
cd risacca
open Risacca.xcodeproj
```

Pick the `Risacca` scheme, choose an iPhone, iPad or "My Mac", set your own team under
Signing & Capabilities, and run.

From the command line:

```sh
swift test
xcodebuild -project Risacca.xcodeproj -scheme Risacca -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project Risacca.xcodeproj -scheme Risacca -destination 'generic/platform=macOS' CODE_SIGNING_ALLOWED=NO build
```

The project file is generated. After adding a build setting, edit `Tools/generate_project.py`
and run it again. New Swift files under `App/` and `Sources/` are picked up without that step.

## Layout

| Path | Contents |
| --- | --- |
| `Sources/RisaccaKit` | Subsonic client, models, lyrics parsing, play queue, sorting, download index. No UI. |
| `Sources/RisaccaUI` | SwiftUI screens, design system, playback engine, downloads, CarPlay templates. |
| `Sources/risacca-snapshots` | Renders the screens to PNG files on a Mac, without opening a window. |
| `App` | The app target: entry point, assets, translations, privacy manifest. |
| `Config` | Info.plist files and entitlements for iOS and macOS. |
| `Tests/RisaccaKitTests` | Unit tests for the core. |

To render every screen with the invented catalogue:

```sh
swift run risacca-snapshots /tmp/risacca-shots
```

Add `--live` to sign in to the public Navidrome demo server instead.

## CarPlay

CarPlay audio apps need the `com.apple.developer.carplay-audio` entitlement, which Apple grants
per developer account. Request it at <https://developer.apple.com/carplay/>, then build with:

```sh
xcodebuild ... RISACCA_IOS_ENTITLEMENTS=Config/Risacca-iOS-CarPlay.entitlements
```

Without the entitlement the app builds and runs, and simply does not appear in the car.

### Lyrics in the car

Apple's CarPlay guidelines say an audio app must not show song lyrics on the car screen.
The lyrics screen for CarPlay is therefore a separate piece (`App/CarPlayLyrics.swift`) behind
the `CARPLAY_LYRICS` compilation flag. It is on by default for personal builds. Turn it off for
anything that goes through App Review:

```sh
xcodebuild ... RISACCA_FEATURE_FLAGS=
```

Whoever builds with the flag on is responsible for using it safely and within local law.

## Privacy

Risacca talks only to the server you type in. There is no analytics, no account and no
third-party service. Your password is never stored: the app keeps a salted token in the keychain.

## License

MIT. See [LICENSE](LICENSE). Risacca is not affiliated with Navidrome.
