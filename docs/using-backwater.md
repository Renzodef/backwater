# Using Backwater

## Finding your way

On an iPhone there are three tabs in the dock at the bottom of the screen:
**Home**, **Library** and **Search**. The dock also holds the mini player.
Tap the mini player to open the full player.

On an iPad and on a Mac there is a sidebar on the left and a player bar along
the bottom.

## Home

Home shows the latest album you added, followed by shelves:

- **Jump back in**: albums you played recently.
- **Recently added**: the newest albums on the server.
- **Most played**: the albums you play most.
- **Discover**: a random pick from your library.

Tap **See all** on a shelf to open the whole list.

## Library

The Library tab lists **Artists**, **Albums**, **Playlists**, **Favorites**
and **Downloads**.

### Sorting and filtering

Each list has a sort button next to its title.

| List | Sort by |
| --- | --- |
| Albums | Title, artist, year, date added, play count, last played |
| Artists | Name, number of albums |
| Favorite songs | Title, artist, album, duration, date added, play count |

The same menu sets the order, ascending or descending. Backwater remembers
your choice. Albums can be shown as a grid or as a list. Artists and
albums have a filter field at the top of the list.

### Favorites

Tap the heart on a song, an album or an artist. Favorites are Navidrome's
"starred" items, so they appear in every other client too. If you tap a heart
while offline, the change is sent when the server is reachable again.

### Playlists

Create a playlist from the Playlists screen, or choose **Add to playlist…**
from the menu of any song or album. Inside a playlist, tap **Edit** to reorder
or remove songs. Playlists are stored on the server and can only be changed
while it is reachable.

## Search

Search looks through artists, albums and songs on the server as you type. When
the server is out of reach it searches what is on the device.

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

The **Downloads** screen shows how much space they use, what is in progress and
anything that failed, with a button to retry. **Remove all** deletes every
download from the device. The music stays on your server.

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
and says so at the top of Home. You can also turn on **Offline mode** in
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

The Mac app has the same screens in a window with a sidebar. The **Playback**
menu has keyboard shortcuts:

| Action | Shortcut |
| --- | --- |
| Play or pause | ⇧⌘P |
| Next | ⌘→ |
| Previous | ⌘← |
| Shuffle | ⇧⌘S |
| Repeat | ⇧⌘R |
