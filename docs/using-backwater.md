# Using Backwater

## Finding your way

Backwater has one main screen. From top to bottom it holds:

- what you pinned,
- your library, as **Albums**, **Artists**, **Songs** or **Playlists**,
- a dock with the mini player and the search field.

Tap one of the four titles to change what you see. Tap the mini player to open
the full player.

On an iPad and on a Mac the same screen sits beside a sidebar, with a player bar
along the bottom and the search field in the toolbar.

## The top of the screen

Hold an album, an artist or a playlist and choose **Pin** to keep it at the top.
Artist and playlist pages also have a pin button. Hold a pin to take
it away.

Tap the sliders at the top right to open **Customize**. There you can:

- show more rows above the library: **Jump back in** for the albums you played
  last, **Rediscover** for albums you have not heard for months, and
  **Most played**,
- change the order of the rows, or hide them all,
- choose which parts of the library you see, and which one opens first,
- set the album order and the cover size,
- sort or remove your pins.

Pins and layout stay on the device. Signing out removes the pins.

## Library

### Cover size

Pinch the albums to change their size. Fingers apart gives fewer, larger covers.
Fingers together ends in a wall of covers, divided by month, year or letter,
depending on the order. The place you were looking at stays in view.

The line below the titles, such as "182, latest arrivals", is a menu. It has the
same sizes, plus a plain list, for when you prefer not to pinch or use a mouse.

### Order

The same menu sets the order. Backwater remembers your choice.

| List | Sort by |
| --- | --- |
| Albums | Title, artist, year, date added, play count, last played |
| Artists | Name, number of albums |
| Songs | Title, artist, album, duration, date added, play count |

In a long list a scale appears at the right edge when you scroll. Drag along it
to jump to a year or a letter.

The first time you open **Songs**, Backwater reads the whole list from your
server. Then it stays on the device and is read again only when albums are added
or removed. Play counts follow after each sync. If you edited tags, pull the list
down to read it again.

### Filters

Filters are in the same menu, and above the search field when you tap it:

- **Favorites** and **Downloaded**,
- **Never played** and **Not heard lately**,
- decades and the genres you have most of.

Two decades or two genres show both. Other filters narrow each other down.
Active filters stay visible above the list. Tap one to remove it.

### Surprise me

**Surprise me** plays a random album among the ones you are looking at, so with
the 1990s filter it stays in the 1990s. In Artists and Playlists it plays a
random artist or playlist. In Songs it shuffles the list, up to 500 songs.

### Favorites

Tap the heart on a song, an album or an artist. Favorites are Navidrome's
"starred" items, so they appear in every other client too. If you tap a heart
while offline, the change is sent when the server is reachable again.

### Playlists

Create a playlist with the plus button in Playlists, or choose **Add to
playlist…** from the menu of any song or album. Inside a playlist, tap **Edit**
to reorder or remove songs. Playlists are stored on the server and can only be
changed while it is reachable.

## Search

The search field is always at the bottom of the screen on an iPhone. On an iPad
and a Mac it is in the toolbar, and ⌘F goes to it.

Results appear as you type, in one list, best matches first. Backwater looks on
the device at once and adds what your server finds a moment later. Accents do
not matter. Filters also apply to the results. Tap a result to open it, or its
play button to hear it.

On iPhone and iPad, tap the microphone to say what you want instead. The music
pauses while Backwater listens.

## The player

The player shows the artwork, a scrubber and the transport controls. Two
buttons at the bottom switch the panel:

- **Lyrics** shows the words of the song. If your server has timed lyrics, the
  current line is highlighted and the list scrolls with the music. Tap any line
  to jump there. Lyrics without timings are shown as plain text.
- **Queue** shows what plays next. Tap **Edit** to reorder (on a Mac, drag the
  rows), swipe a song to remove it, or tap **Clear** to empty the list. **Play next** and **Add to queue** in any song menu put songs here.

Shuffle and repeat sit beside the transport controls. Repeat cycles through
off, all and one. The AirPlay button picks a speaker.

**Sleep timer**, in the menu at the top right, pauses the music after a while
or at the end of the song. The time left is shown at the top of the player, and
the volume fades out during the last seconds.

Playback continues when the app is in the background. The lock screen, Control
Center and headphone buttons control it.

If you allow it in Settings, Backwater tells the server what you played, so
play counts and any scrobbling set up in Navidrome keep working.

## Downloads

Tap the download button on an album or a playlist, or choose **Download** from
a song menu. Downloads continue while the app is in the background.

Choose the **Downloaded** filter to see them. The top of the list shows how much
space they use, and **Remove all** deletes every download from the device. The
music stays on your server. Downloads in progress, and any that failed, are shown
above the library with a button to retry.

Turn on **Download favorites** in Settings to keep them on the device: a heart
on a song or an album also downloads it. When you take the heart away, the
download is removed at the next sync, unless you downloaded it yourself or a
downloaded playlist needs it. A favorite whose download you remove by hand does
not come back on its own. Favorite artists are not downloaded.

When you change the server address, everything on the device stays, whatever the
favorites on the new server are.

Downloaded files are kept out of device backups.

### Offline

When the server cannot be reached, Backwater shows only what is on the device
and says so at the top of the screen. You can also turn on **Offline mode** in
Settings to stay on downloads on purpose, for example to save mobile data.

## Settings

| Section | What it does |
| --- | --- |
| Server | Shows the address in use, whether it is the home or the remote one, and the server version. **Address and password** changes them without signing out, so your downloads stay. Offline mode is here. |
| Library | When the last sync happened, a button to sync now, and the size of the saved library data. |
| Playback | Streaming quality on Wi-Fi and on mobile data, whether to send play history to the server, even volume and the sleep timer. |
| Lyrics | Text size, and timing if the words come too soon or too late. The timing also applies to CarPlay. |
| Downloads | Download quality, whether to download on mobile data, **Download favorites**, and a button to remove every download. |
| Covers | The size of the cover cache and its limit, a button to get every cover again, and one to clear the cache. |
| Appearance | Follow the system, or always light or dark. |
| About | Version and a link to the source code. |

### Sync

Backwater reads your library when it opens, when you come back to it after five
minutes, and every 15 minutes while you use it, also in the car. **Sync now**
does it at once.

A sync shows what your server knows. New files appear after Navidrome has
scanned them, on the schedule set on the server.

### Covers

**Refresh covers** gets every cover from the server again, including the ones
stored with your downloads. Use it after you change artwork on the server. If a
cover cannot be fetched, a download keeps the one it has.

**Clear cover cache** only frees space. Covers come back as you browse, and the
ones stored with downloads are not touched. When the cache reaches its limit,
the covers you have not seen for the longest time are removed.

### Even volume

Even volume turns loud music down, so albums play at a similar level. It reads
the ReplayGain tags in your files, for each song or for the whole album.

Songs without tags are lowered by 8 dB, which is what a typical modern recording
needs. For an accurate result, add ReplayGain tags to your files. The app cannot
make a quiet song louder than its file.

### Quality

**Original** plays the file exactly as it is on your server. Formats the device
cannot play are converted by the server automatically. **High**, **Medium** and
**Low** ask the server for MP3 at 320, 192 or 128 kbps, which uses less data.

Converting needs ffmpeg on the server. When the server answers with an error,
Backwater uses the original file, says so in Settings, and asks again a day later.
Downloads that failed are tried again when you open the app.

## On the Mac

The Mac app has the same screen in a window with a sidebar for the library,
favorites, downloads and your playlists. The **Playback** menu has keyboard
shortcuts:

| Action | Shortcut |
| --- | --- |
| Play or pause | ⇧⌘P |
| Next | ⌘→ |
| Previous | ⌘← |
| Shuffle | ⇧⌘S |
| Repeat | ⇧⌘R |
| Search | ⌘F |
