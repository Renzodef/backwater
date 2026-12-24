# CarPlay

## What you get

Backwater appears on the car screen as an audio app with one page, like on the
phone. From the top down:

- **Buttons** for voice search, typing, and the part of the library to show:
  Albums, Artists or Playlists. The page starts with the part you last used on
  the phone. CarPlay decides how many buttons fit, and the others become rows.
- **Recently played**, when your server keeps a play history.
- **Your library**, in the order you chose on the phone, with the same
  headings. Favorites is always the first playlist.

When something is downloaded, the arrow in the corner shows only that. When the
server is out of reach, CarPlay shows what is downloaded without asking.

Open an album, an artist or a playlist for **Play**, **Shuffle**, **Play next**
and **Play last**. To add only some songs, tap **Select** in the corner, tick
them and choose where they go.

The Now Playing screen has shuffle, repeat and favorite buttons, the queue, and
a button that opens the album of the current song.

## The queue

Open **Up next** on the Now Playing screen. A tap plays a song. To change the
queue, tap **Edit**, tick the songs, then choose **Remove**, **To the top** or
**To the end**. CarPlay has no swiping or dragging in lists, so this replaces
both.

## Good to know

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

You can also ask Siri for music on Backwater, with the button on the steering wheel.
See [Siri](using-backwater.md#siri).

**Type to search** opens the CarPlay keyboard. Cars may block it while moving.

Apple decides which screens each kind of app may use, and that changes with
the iOS version. If yours refuses the keyboard, the button goes away. If it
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

Backwater keeps lyrics as a separate piece, `App/CarPlayLyrics.swift`, behind
the `CARPLAY_LYRICS` compilation flag. When the flag is on, the Now Playing
screen gets a **karaoke** button, the microphone. It replaces the cover with the
line being sung, in large type, between the line before and the lines after,
like on the phone. It needs synced lyrics, and the button only appears when the
song has them. The choice is remembered.

iOS uses one picture of the current song for the car and for the phone. While
karaoke is on in the car, the lock screen and Control Center show the lyrics
too. The cover returns when you turn karaoke off or the car disconnects.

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

CarPlay, karaoke and the queue have been used in a real car up to build 8. The
single page and editing the queue in the car are newer.

Builds 9 to 16 gave the lock screen the real cover as animated artwork, to keep
the lyrics off the phone. Karaoke then stopped showing in the car, so build 17
went back to one picture for both.
