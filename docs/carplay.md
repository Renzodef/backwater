# CarPlay

## What you get

Backwater appears on the car screen as an audio app with four tabs.

| Tab | Contents |
| --- | --- |
| Home | Albums you played recently, when your server keeps a play history, and albums you added recently. |
| Library | Artists, Albums and Downloads. |
| Playlists | Favorites, with the songs and albums that have a heart, then your Navidrome playlists. |
| Search | Voice search, and typing with the CarPlay keyboard. |

Open an album or a playlist to see its songs, with **Play** and **Shuffle** at
the top. The Now Playing screen has shuffle, repeat and favorite buttons, the
**Up next** list, and a button that opens the album of the current song.

When the server is out of reach, CarPlay shows what is downloaded on the phone.

Sign in on the phone first. CarPlay has no keyboard screen for that.

Lists in the car are shorter than on the phone. CarPlay limits how many rows an
app may show, and the limit depends on the car.

## Search

**Voice search** pauses the music, listens for a few seconds and opens the
results. Say an artist, an album or a song, in the language of your iPhone.
Phrases such as "play Aces High by Iron Maiden" work too. The first time, the
iPhone asks for the microphone and for speech recognition, so do that before
you drive. Speech is recognized on the phone when iOS supports it for your
language. Otherwise iOS sends the audio to Apple.

**Type to search** opens the CarPlay keyboard. Cars may block it while moving.

Apple decides which screens each kind of app may use, and that changes with
the iOS version. If yours refuses the keyboard, the row goes away. If it
refuses the voice screen, a plain list takes its place.

## The entitlement

Apple lets an app onto CarPlay only if the developer account has the CarPlay
audio entitlement, `com.apple.developer.carplay-audio`. You request it from
Apple at <https://developer.apple.com/carplay/>. Approval is per account and
can take a while.

After approval, open your App ID in the Apple Developer site, tick **CarPlay
Audio App (CarPlay framework)** and save. The App Store Connect API cannot do
this step. It invalidates your provisioning profiles, so create a new one.

Then build with the CarPlay entitlements file:

```sh
xcodebuild -project Backwater.xcodeproj -scheme Backwater \
  -destination 'generic/platform=iOS' \
  BACKWATER_IOS_ENTITLEMENTS=Config/Backwater-iOS-CarPlay.entitlements build
```

Without the entitlement the app still builds and runs. It just does not appear
in the car.

## Lyrics in the car

Apple's CarPlay guidelines for audio apps say that song lyrics must not be
shown on the car screen. An app that shows them will not pass App Review.

Backwater keeps that screen as a separate piece, `App/CarPlayLyrics.swift`,
behind the `CARPLAY_LYRICS` compilation flag. When the flag is on, the Now
Playing screen gets two more buttons.

- **Karaoke** (the microphone) replaces the cover with the line being sung, in
  large type, between the line before and the lines after. It needs synced
  lyrics, and the button only appears when the song has them. The choice is
  remembered. While it is on, the lock screen shows the same image, because
  iOS uses one picture for both. The cover returns when the car disconnects.
- **Lyrics** (the speech bubble) opens a short list of lines, with the current
  one first, that moves with the song. Tapping a line jumps to it.

CarPlay does not let an audio app draw its own full screen, so karaoke uses the
space of the cover.

The flag is on by default, which suits a build you make for yourself. Turn it
off for anything that goes through App Review:

```sh
xcodebuild -project Backwater.xcodeproj -scheme Backwater \
  -destination 'generic/platform=iOS' BACKWATER_FEATURE_FLAGS= build
```

Reading while driving is dangerous and may be illegal where you live. If you
build with the flag on, the lyrics are for your passengers.

## Status

CarPlay has been used in a real car with build 2. Search, voice search and
karaoke came later and have not been tried in a car yet.
