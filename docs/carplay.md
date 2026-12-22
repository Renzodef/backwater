# CarPlay

## What you get

Backwater appears on the car screen as an audio app with three tabs.

| Tab | Contents |
| --- | --- |
| Home | Albums you played recently and albums you added recently. |
| Library | Artists, Albums, Favorites and Downloads. |
| Playlists | Your Navidrome playlists. |

Open an album or a playlist to see its songs, with **Play** and **Shuffle** at
the top. The Now Playing screen has shuffle, repeat and favorite buttons, the
**Up next** list, and a button that opens the album of the current song.

When the server is out of reach, CarPlay shows what is downloaded on the phone.

Sign in on the phone first. CarPlay has no keyboard screen for that.

Lists in the car are shorter than on the phone. CarPlay limits how many rows an
app may show, and the limit depends on the car.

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
Playing screen gets a lyrics button. It opens a short list of lines, with the
current one first, that moves with the song. Tapping a line jumps to it.

The flag is on by default, which suits a build you make for yourself. Turn it
off for anything that goes through App Review:

```sh
xcodebuild -project Backwater.xcodeproj -scheme Backwater \
  -destination 'generic/platform=iOS' BACKWATER_FEATURE_FLAGS= build
```

Reading while driving is dangerous and may be illegal where you live. If you
build with the flag on, the lyrics are for your passengers.

## Status

The CarPlay code compiles and has been reviewed, but it has not been run in a
car or in the CarPlay Simulator yet.
