# FAQ

### What is Backwater?

A music player for the music on your own [Navidrome](https://www.navidrome.org)
server. It runs on iPhone, iPad, Mac, Apple Watch and CarPlay.

### Why is it called Backwater?

A backwater is a stretch of still water beside a river, out of reach of the
main stream. Your library sits on your own server, away from the big streaming
services, and it is quiet there.

### Is it on the App Store?

Yes, for iPhone and iPad, on the [App Store](https://apps.apple.com/app/id6850771382). It is
free. The Mac app is not there: you build it from source. See the
[README](../README.md#quick-start).

### Which servers does it work with?

Navidrome. Backwater uses the Subsonic API with the OpenSubsonic extensions.
Other servers that implement them may work, but only Navidrome is tested.

### Can I use more than one server?

Yes. See [More than one server](using-backwater.md#more-than-one-server).

### My server is behind Cloudflare Access. Can Backwater reach it?

Yes, with a service token. See
[A server behind a sign-in page](getting-started.md#a-server-behind-a-sign-in-page).

### Which system versions do I need?

iOS 26, iPadOS 26, macOS 26 or watchOS 26.

### Does Backwater collect anything?

No. It talks only to the server you type in. There is no analytics and no account.
One switch in Settings, off at first, also asks ListenBrainz, and sometimes
MusicBrainz, which songs are popular. See the [privacy policy](privacy.md#popular-songs).

### Is my password stored?

No. Backwater keeps a salted token in the system keychain, which is what the
Subsonic API uses to sign in. Signing out deletes it.

### Where are playlists and favorites stored?

On your server. Favorites are Navidrome's starred songs. Other clients see the
same playlists and the same hearts.

### Can I use it without a connection?

Yes, for the music you downloaded. See
[Downloads](using-backwater.md#downloads).

### Does the music stop where there is no signal?

Not at once. The next ten songs are already on the device while you listen. See
[When the connection drops](using-backwater.md#when-the-connection-drops).

### Why does music go on after my album?

Similar music follows when the queue ends. Turn off **Keep playing similar music** in
Settings if you prefer silence.

### Siri does not find an artist. Why?

Siri needs some time to learn the names after you allow it, and unusual names can
take a few tries. Say "on Backwater" at the end, otherwise Siri asks another music
app. See [Siri](using-backwater.md#siri-and-shortcuts).

### Can an assistant play music for me?

Yes. Siri and the Shortcuts app can do it on the device, and other assistants can through
a small [MCP server](../mcp/README.md) that you run yourself. See [Assistants](assistants.md).

### Why does the watch download so slowly?

The system decides when an app on the watch may use the network. It is fastest
with the watch on its charger, on Wi-Fi, and the app open.

### Why are some lyrics not synced?

Lyrics scroll with the song only when your server has timings for them.
Backwater shows what Navidrome returns: timed lyrics line by line, or word by word when
the server has those times too, plain lyrics as text, and nothing when it has none.

### The lyrics are timed, but too early or too late. Can I fix that?

Yes. The timings were probably made for another recording of the song. Tap the
metronome in the lyrics, then **Earlier** or **Later**.

### The home network address does not connect. Why?

- Allow the local network permission when the system asks. You can change it
  later in the system settings for Backwater.
- Check that the address includes the port, for example `192.168.1.20:4533`.
- Plain HTTP only works for local addresses. A server on the internet needs HTTPS.

### Why does Backwater not appear on CarPlay?

CarPlay audio apps need an entitlement from Apple. See [CarPlay](carplay.md).

### Can I see lyrics on CarPlay?

Only in a build you make for yourself. Apple does not allow lyrics on the car
screen, so that screen is a build option. See
[Lyrics in the car](carplay.md#lyrics-in-the-car).

### Why does an album have no stars?

Stars are off until you turn on **Popular songs** in Settings. After that, an album
without stars says why on its page: ListenBrainz and MusicBrainz do
not recognize its songs, almost nobody there has played them, you are offline, or there
was no answer. Backwater looks again each time you open an album without
stars, and when you choose **Recalculate stars** in its menu. See [Popular songs](using-backwater.md#popular-songs).

### Seeking does not work on mobile data. Why?

On mobile data Backwater asks the server for MP3 at a lower bitrate by default.
Some servers cannot seek inside a stream they are converting. Set the quality
on mobile data to **Original** in Settings to avoid conversion.

### Why can I not change the audio quality?

Your server does not convert music, so every song plays as it is. Navidrome needs
ffmpeg for that. See [Quality](using-backwater.md#quality).

### How do I report a problem?

Open an [issue](https://github.com/Renzodef/backwater/issues). Say which device
and system version you use and what you did before the problem appeared. Do not
include your server address or password.
