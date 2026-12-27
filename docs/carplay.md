# CarPlay

## What you get

Backwater appears on the car screen as an audio app with one page, like on the
phone. From the top down:

- **Three buttons** for the part of the library to show: Albums, Artists or
  Playlists. The page starts with the part you last used on the phone.
- **Your library**, in the same order as on the phone, with the same headings.
  Favorites is always the first playlist.

In the corner there are two more buttons:

- **The order**, in words, for example **Latest arrivals**. Tap it to choose
  another one. The car and the phone share this setting, so a change in one
  place is a change in both. When something is downloaded, you can also choose
  to see only that.
- **Search**, see [below](#search).

When the server is out of reach, CarPlay shows what is downloaded without
asking.

Open an album, an artist or a playlist for **Play**, **Shuffle**, **Play next**
and **Play last**. To add only some songs, tap **Select** in the corner, tick
them and choose where they go.

The Now Playing screen has shuffle, repeat and favorite buttons, the queue, and
a button that opens the album of the current song.

## The queue

Open **Queue** on the Now Playing screen. The current song is at the top and the
songs after it are below, and the list follows the music. A tap plays a song. To
change the queue, tap **Edit**, tick the songs, then choose **Remove**, **To the top** or
**To the end**. CarPlay has no swiping or dragging in lists, so this replaces
both.

## Good to know

Sign in on the phone first. CarPlay has no keyboard screen for that.

Lists in the car are shorter than on the phone. CarPlay limits how many rows an
app may show, and the limit depends on the car.

## Search

The magnifying glass pauses the music, listens for a few seconds and opens the
results. Say an artist, an album or a song, in the language of your iPhone.
Phrases such as "play Aces High by Iron Maiden" work too. The first time, the
iPhone asks for the microphone and for speech recognition, so do that before
you drive. Speech is recognized on the phone when iOS supports it for your
language. Otherwise iOS sends the audio to Apple.

You can also ask Siri for music on Backwater, with the button on the steering wheel.
See [Siri](using-backwater.md#siri-and-shortcuts).

To type instead, tap the keyboard button while Backwater listens. Before iOS
26.4 the car asks first whether you want to speak or type. If Backwater may not
use the microphone, search opens the keyboard right away. Cars may block the
keyboard while moving.

Apple decides which screens each kind of app may use, and that changes with
the iOS version. If yours refuses the keyboard, its button goes away. If it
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
screen gets a **karaoke** button, the microphone. It only appears when the song
has synced lyrics.

Karaoke fills the car screen with the line being sung, in large type over the
blurred cover. A long line comes in parts, each at its moment. The screen stays
open from one song to the next, and shows the name of a song that has no synced
lyrics. The back arrow closes it and turns karaoke off.

When you switch to the dashboard, the map or another app with karaoke on, the
line takes the place of the artist wherever CarPlay shows the current song. iOS
has one description of the current song for the car and for the phone, so the
lock screen and Control Center show the line too. The artist returns when you
turn karaoke off or the car disconnects.

CarPlay does not let an audio app draw its own screen. The only one with large
text and nothing else is the screen made for voice control, so karaoke uses
that. It needs iOS 26.4 or later and shows two lines of text at most. Where
CarPlay refuses it, the lyrics take the place of the cover instead.

The flag is on by default, which suits a build you make for yourself. Turn it
off for anything that goes through App Review:

```sh
xcodebuild -project Backwater.xcodeproj -scheme Backwater \
  -destination 'generic/platform=iOS' BACKWATER_FEATURE_FLAGS= build
```

Reading while driving is dangerous and may be illegal where you live. If you
build with the flag on, the lyrics are for your passengers.

## Status

CarPlay, the first karaoke and the queue have been used in a real car. The full
screen karaoke, the three sections, the order button and the queue with the
current song are newer. They were tried on the iOS 27 simulator with CarPlay's
own screens, not in a car yet.

Builds 9 to 16 gave the lock screen the real cover as animated artwork, to keep
the lyrics off the phone. Karaoke then stopped showing in the car. A new title
for the same song has a similar effect: CarPlay takes one only every 15 seconds.
That is why the line goes where the artist is.
