# Backwater on Android, Windows and Linux

The folder `multiplatform` holds a second Backwater, written in Kotlin with
[Compose Multiplatform](https://www.jetbrains.com/compose-multiplatform/). It
looks and works like the app for Apple devices, and it uses the same server, so
playlists, favorites and the queue are the same everywhere. It shares no code
with the Swift app: the logic was carried over, together with its tests.

This is a first version. It has been tested by programs more than by people.

## Getting it

There is no release and no store page yet. Every change to `multiplatform` is
built by the workflow [Android, Windows and Linux](https://github.com/Renzodef/backwater/actions/workflows/multiplatform.yml).
Open its latest run with a green mark and take the packages from the bottom of
the page. GitHub asks you to sign in for this.

| System | Package | How |
| --- | --- | --- |
| Android 8 or later | `backwater-….apk` | Open it on the phone and allow the installation |
| Windows 10 or 11, x64 | `Backwater-….msi`, or the `.zip` without an installation | It is not signed, so Windows asks before the first start |
| Debian, Ubuntu and the like, x64 | `backwater_…_amd64.deb` | `sudo apt install ./backwater_…_amd64.deb` |
| Other Linux systems, x64 | `backwater-…-linux-x64.tar.gz` | Unpack it and start `bin/Backwater` |

The Android package is signed with a key that is made anew for each build. To
install a newer one, remove the old one first. Your music stays on the server,
but you have to sign in again and to repeat your downloads.

## What is there

- The library on one screen with albums, artists and playlists, covers in four
  sizes or as a list, orders, filters, search and the rows from the play history.
- Favorites, playlists that can be made, changed and put in order, and the queue
  that goes on from another device.
- The player with synced lyrics, timing that can be corrected for each song, a
  queue that can be edited, shuffle, repeat and the sleep timer.
- Songs that join without a gap, a ten-band equalizer with the same presets as
  the Apple app, and even volume.
- Lyrics that follow the server: the copy on the device shows at once, and better
  words take its place when the song starts. New times also end the correction
  that was made for the old ones.
- Downloads, offline mode, and up to ten songs fetched ahead.
- A server address and a home address, quality for Wi-Fi and mobile data, light
  and dark, English and Italian.
- On Android: music in the background, the notification and the lock screen,
  buttons on headsets and watches.
- On Linux: media keys and the player of the desktop, over MPRIS.

## What is missing

- Stars for popular songs, voice assistants, widgets, watches and cars.
  Android Auto is not supported.
- Media keys on Windows. The keys of the keyboard work while the window is in
  front: space plays and pauses, Ctrl with the arrows changes the song, Ctrl+F
  searches, Ctrl+comma opens the settings and Esc goes back.
- Packages for ARM computers.
- On Android, a headset cannot start the music again after the system has closed
  the app, and downloads stop when the app is closed.
- On Android, two songs with different sample rates can have a tiny gap between
  them. On computers there is none.
- On Android, an AAC file that does not say where its sound ends can add up to 23
  milliseconds of silence. Files from iTunes and most stores do say it.
- On Linux, the media keys need a session bus with a file, which desktops with
  systemd have.
- On computers, a certificate that you made yourself has to be known to Java.
  On Android, one that is installed on the phone is enough.

## Your account

The app never stores your password. It keeps a token that only works for
Navidrome. On Android the token is encrypted with a key that does not leave the
secure hardware. On Windows and Linux it is in a file that only your user can
read.

| System | Data | Can be deleted at any time |
| --- | --- | --- |
| Windows | `%LOCALAPPDATA%\Backwater\Data` | `%LOCALAPPDATA%\Backwater\Cache` |
| Linux | `~/.local/share/backwater` | `~/.cache/backwater` |

## Building it

You need JDK 21, and the Android SDK with platform 37 for the Android app.

```sh
cd multiplatform
./gradlew :shared:desktopTest :desktopApp:test      # tests, and pictures of every screen
./gradlew :desktopApp:run --args=--demo             # the app with an invented library, without a server
./gradlew :desktopApp:packageDeb                    # or packageMsi, on the system the package is for
./gradlew :androidApp:assembleDebug :shared:testAndroidHostTest
```

| Path | Contents |
| --- | --- |
| `shared/src/commonMain` | Nearly everything: the Subsonic client, lyrics, queue, sorting, the equalizer, the app model and all screens. |
| `shared/src/androidMain` | Sound with Media3, the account in the Keystore, the network. |
| `shared/src/desktopMain` | Sound with FFmpeg and Java Sound, files, the network. |
| `shared/src/testServer` | A small music server for the tests of all systems. |
| `androidApp` | The activity, the service that plays in the background, the icon. |
| `desktopApp` | The window, MPRIS and the packages. |
| `ffmpeg` | Picks the four FFmpeg libraries that are needed for the system of the build. |
| `tools` | Scripts for the build server, and the one that makes the recordings for the tests. |

`:shared:desktopTest` draws every screen into `shared/build/screens`, without
opening a window. Look at these pictures after a change to the screens. The
texts are in `shared/src/commonMain/composeResources`, one file for each language.

### How songs join

On computers, FFmpeg decodes each song into samples. The end of one song and the
beginning of the next go into the same open sound line, after the silence that
MP3 and AAC add has been cut off, so no sample is lost or added. The tests cut a
recording in two, play both halves in FLAC, MP3 and AAC, and compare the result
with the whole.

On Android, ExoPlayer does the same with the decoders of the phone. The
equalizer and the volume of each song sit between the decoder and the output,
and change at the exact sample where a song begins. The same recordings are
played on an emulator for each build.

### The build server

The workflow runs the tests on Linux, Windows and an Android emulator, makes the
packages, installs them and starts each one once. `Backwater --check <folder>
<songs…>` is what it calls for that: the app opens with the invented library,
takes two pictures of its window, decodes the songs, writes `report.txt` and
leaves.

## Licenses

The code is under the MIT License like the rest of Backwater. The packages also
contain FFmpeg under the LGPL 3, the font Source Serif under the Open Font
License, and libraries under the Apache License 2.0 and the MIT License. The app
lists them under Settings, Licenses.
