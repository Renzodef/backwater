# Backwater on Android, Windows and Linux

The folder `multiplatform` holds a second Backwater, written in Kotlin with
[Compose Multiplatform](https://www.jetbrains.com/compose-multiplatform/). It
looks and works like the app for Apple devices, and it uses the same server, so
playlists, favorites and the queue are the same everywhere. It shares no code
with the Swift app: the logic was carried over, together with its tests.

This is still a test version. It has been tested by programs more than by people.

## Getting it

Take the package for your system from the [test version 1.2.0](https://github.com/Renzodef/backwater/releases/tag/multiplatform-v1.2.0).
There is no store page yet.

| System | Package | How |
| --- | --- | --- |
| Android 8 or later | `backwater-….apk` | Open it on the phone and allow the installation |
| Windows 10 or 11, x64 | `Backwater-….msi`, or the `.zip` without an installation | It is not signed, so Windows asks before the first start |
| Debian, Ubuntu and the like, x64 | `backwater_…_amd64.deb` | `sudo apt install ./backwater_…_amd64.deb` |
| Other Linux systems, x64 | `backwater-…-linux-x64.tar.gz` | Unpack it and start `bin/Backwater` |

A newer version installs over the older one and keeps your account and your
downloads. The app does not look for new versions by itself. The certificate of
the Android package has this SHA-256:

```
54:72:32:8E:E4:5B:C6:75:27:84:A2:90:F8:4B:CB:25:F7:E2:3B:FE:56:1F:62:70:1E:60:E6:E9:E5:24:47:00
```

The packages of every change are at the bottom of the latest green run of the
workflow [Android, Windows and Linux](https://github.com/Renzodef/backwater/actions/workflows/multiplatform.yml),
for people who are signed in to GitHub. The Android package there has another
key, made anew each time, so it does not install over a release.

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
- Stars beside the most played songs of an album, off at first. They work like
  [on Apple devices](using-backwater.md#popular-songs).
- Downloads, offline mode, and up to ten songs fetched ahead.
- A server address and a home address, quality for Wi-Fi and mobile data, light
  and dark, English and Italian.
- On Android: music in the background, the notification and the lock screen,
  buttons on headsets and watches. After the app was closed, the play button of a
  headset goes on with the last queue at the place where it stopped.
- On Android: the library in Android Auto, with search. A song brings the rest of
  its album or playlist along, and without a connection the car shows what is on
  the phone.
- On Android: "Play … on Backwater", said to the Google Assistant, with the name
  of an album, an artist, a playlist, a song or a genre.
- On Android: a widget for the home screen with the cover, play and next.
- On Android: downloads that go on when the app is closed, with a notification
  that shows how far they are and can cancel them. They start again by themselves
  when the network or the server was gone.
- On Windows: media keys, and the song with its cover in the panel next to the
  volume control.
- On Linux: media keys and the player of the desktop, over MPRIS.

## What is missing

- The [links to other sites](using-backwater.md#links-to-other-sites). The scale at the
  edge of a long list has letters and years here, where Apple devices have dots.
- An app for watches. The buttons of a watch control the music on the phone.
- Voice assistants and widgets on Windows and Linux.
- Android Auto and the Google Assistant were tried with programs that ask the same
  questions, but not yet in a car or with a voice.
- Packages made for ARM computers. Windows 11 on ARM runs the x64 package and
  translates it, which the build server tries for each change.
- On Android, music that follows a recording with fewer than 44,100 samples a
  second starts after a tiny gap, because it would sound dull at that rate.
- On Android, an AAC file that does not say where its sound ends can add up to 23
  milliseconds of silence. Files from iTunes and most stores do say it.
- On Android 8, programs that look for music with the classes of the system
  instead of the ones in the libraries of Google find an empty library. Android
  tells an app who is asking only since version 9.
- On Linux, the media keys need a session bus with a file, which desktops with
  systemd have.

## Keys

While the window is in front, space plays and pauses, Ctrl with the arrows
changes the song, Ctrl+F searches, Ctrl+comma opens the settings and Esc goes
back. In a search, Esc empties the field first. The media keys work from
everywhere.

## A certificate of your own

If you made the certificate of your server yourself, install it where your system
keeps the ones it trusts. On Windows that is "Trusted Root Certification
Authorities", on Debian and Ubuntu `/usr/local/share/ca-certificates` followed by
`sudo update-ca-certificates`, on Android the security settings. Backwater trusts
what your system trusts.

## Android Auto

Android Auto hides apps that do not come from a store. To see Backwater in the
car, open the settings of Android Auto on the phone, tap "Version" near the end
and then "Version and permission info" ten times. After that, choose "Developer
settings" in the menu and turn on "Unknown sources".

The car shows albums, artists and playlists in the order that you chose in the
app. A list with more than 300 entries becomes folders, with the letters, months
or years of that order as names.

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
| `androidApp` | The activity, the service that plays in the background and answers cars and assistants, the widget, downloads without the app, the icon. |
| `desktopApp` | The window, MPRIS, the media keys of Windows and the packages. |
| `desktopApp/windows` | A small C++ library, because Java cannot reach the media keys. Built along with the app on a computer with the C++ tools of Visual Studio. |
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
and change at the exact sample where a song begins. A song with another sample
rate is brought to the rate of the one before it, because the output of the
system would have to be closed to change it. That is done with a windowed sinc
filter, which keeps everything up to 20 kHz and leaves errors more than 100 dB
below the music. The same recordings are played on an emulator for each build.

Phones with Android 8.0 may have no decoder for FLAC, and a download keeps the
format of the file on the server. Only on a phone without one, `FlacDecoder.kt`
does that work before the sound reaches ExoPlayer. The tests compare its result
with the checksum that every FLAC file carries.

### The build server

The workflow runs the tests on Linux, Windows and on emulators with Android 8 and
Android 16, makes the packages, installs them and starts each one once. On the
emulators it also closes the app and lets a headset, the widget, an assistant and
a car start it again. `Backwater --check <folder>
<songs…>` is what it calls for that: the app opens with the invented library,
takes two pictures of its window, decodes the songs, writes `report.txt` and
leaves. When it gets stuck, it prints what each thread was doing. On Linux
`tools/start-often.sh` does this 40 times in a row, to find what fails only now
and then.

### Making a release

1. Raise `backwater.version` and `backwater.versionCode` in `gradle.properties`.
   Windows and Android only replace an older version with a higher number.
2. Wait for the workflow to be green and download its packages.
3. Sign the Android package with `tools/sign-apk.sh <package of the build server> <signed package>`.
   The key is in a private folder on the computer of the owner. Without that key
   nobody can make an update for the people who have the app.
4. Publish the packages with a file of their SHA-256 sums, on a tag like
   `multiplatform-v1.0.0` at the commit of the run.

## Licenses

The code is under the MIT License like the rest of Backwater. The packages also
contain FFmpeg under the LGPL 3, the font Source Serif under the Open Font
License, and libraries under the Apache License 2.0 and the MIT License. The app
lists them under Settings, Licenses.
