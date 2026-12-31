# Using Backwater

## Finding your way

Backwater has one main screen. From top to bottom it holds:

- what you play most, when your server keeps a [play history](#play-history),
- your library, as **Albums**, **Artists** or **Playlists**,
- a dock with the mini player and the search field.

Tap one of the three titles to change what you see. The app opens again where you
left it. Tap the mini player to open the full player, or drag its bar to move within the song.

There is no list of every song. Search finds any of them, and the ones you love
are in [Favorites](#favorites).

On an iPad and on a Mac it is the same screen. The player in the dock has more
buttons there, and Settings is in the toolbar.

## Play history

When your server keeps a play history, three rows appear above the library by
themselves: **Recently played**, **Most played**, and **Rediscover** for albums
you have not heard for months. Tap a title to see the whole row as a page. The
orders and filters that depend on what was played appear too.

Without a history none of this is there, and Settings says that it is not
available. Navidrome counts plays unless it was set up not to.

To do without it, turn off **Play history** in Settings. The
rows go away, and Backwater stops reporting the songs you play.

## Library

### Cover size

Pinch the albums to change their size. Fingers apart gives fewer, larger covers.
Fingers together ends in a wall of covers, divided by month, year or letter,
depending on the order. The place you were looking at stays in view.

**Albums** in Settings has the same sizes, plus a plain list, for when you prefer not
to pinch or use a mouse.

### Order

The line below the titles, such as "182, latest arrivals", is a menu. It sets the order,
and Backwater remembers your choice.

| List | Sort by |
| --- | --- |
| Albums | Title, artist, year, date added, play count, last played |
| Artists | Name, date added, number of albums |
| Playlists | Name, last changed, number of songs |

Your server keeps no date for artists, so **Date added** goes by the newest album of
each one. **Favorites** always stays the first playlist. The menu for playlists is there
once you have two others to put in order.

In a long list a row of dots appears at the right edge when you scroll. Each one stands
for a letter, a year or a month, whatever the list is sorted by. Tap one or drag along
them to jump. The dots below your finger grow, and the place shows beside it.

While you scroll a long page, a button above the search field takes you all the way: to
the end when you are going down, and back to the top when you are going up. It leaves
when the page has rested for a moment.

### Filters

**Downloaded**, **Never played** and **Not heard lately** are in the same menu, and
above the search field when you tap it. Each shows up only when there is something to
find with it. Together they narrow each other down. Active filters stay visible above the
list. Tap one to remove it.

### Select several

Hold an album, an artist or a song and choose **Select**, or tap the tick above the list. In an album,
**Select songs** is in the menu with the three dots. Then tap everything you want, or **Select all**.

What you can do with it takes the place of the player: download, remove the downloads, add to a playlist and,
with songs, the heart. **More** plays the selection or puts it in the queue, and takes songs out of a playlist
of yours. Before downloads are removed, Backwater asks once for all of them and says how many songs go and
which favorites stay. The cross ends the selection without changing anything. On the Mac, so does Esc, and ⌘A
selects everything.

### Favorites

Tap the heart on a song and it goes into **Favorites**, which is always the first
playlist, with the newest heart on top unless you [choose another order](#playlists). You can play it, download it and add songs
to it like to any other playlist. It cannot be renamed or deleted. Swipe a song away
and it loses its heart.

Hearts are Navidrome's "starred" songs, so they appear in every other client too.
Navidrome can also star albums and artists. Backwater does not show those stars and
leaves them as they are.
If you tap a heart while offline, the change is sent when the server is reachable
again.

### Playlists

Create a playlist with the plus button in Playlists, or choose **Add to
playlist…** from the menu of any song or album. Swipe a song to remove it.
Playlists are stored on the server and can only be changed while it is reachable.

The line above the songs says how they are sorted. Tap it to choose:

| Order | What comes first |
| --- | --- |
| Playlist order | The songs as they were put together. **Favorites** has **Date added** instead, with the newest heart on top. |
| Title, artist, album, year | Songs of the same artist, album or year stay together, as on their albums |

Backwater remembers the choice for each playlist. **Play**, the queue and CarPlay
follow it. It stays on this device: on the server and in other clients nothing moves.
On the watch, playlists keep their own order.

To change the playlist's own order, choose **Move songs** in the same menu and drag
them. On the Mac, drag them while the playlist is in its own order.

## Search

The search field is always at the bottom of the screen. With a keyboard, ⌘F goes to
it.

Results appear as you type, in one list, best matches first. Backwater looks on
the device at once and adds what your server finds a moment later. Accents do
not matter. Filters also apply to the results. Tap a result to open it, or its
play button to hear it.

The X in the field clears the text and keeps the search open. With an empty field it
closes the search.

On iPhone and iPad, tap the microphone to say what you want instead. The music
pauses while Backwater listens.

### Artists

An artist's page has their albums, similar artists and a short biography when your
server knows one. Tap the round picture to see it whole and large, or the cover on the
page of an album. Pinch or double-tap to look closer.

## The player

The player shows the artwork, a scrubber and the transport controls. Below
the title are the album and the artist. Tap one to go to its page. When the song was
started from a playlist, the name of the playlist is at the top, and a tap opens it. Tap
the cover to see it whole and large. Two buttons at the bottom switch the panel:

- **Lyrics** shows the words of the song. If your server has timed lyrics, the
  current line is highlighted and the list scrolls with the music. Tap any line
  to jump there. When the server also knows the time of every word, the current line
  fills up as it is sung. That needs lyrics with word timings and a server that passes
  them on. Lyrics without timings are shown as plain text. If the words come
  too soon or too late, tap the metronome and then **Earlier** or **Later**. Each tap
  moves them by a tenth of a second, up to ten seconds. This applies to that song
  only, also on CarPlay, and stays on the device. Tap the number to go back to the
  original timing.
  When you improve the words on your server, the app picks them up the next time the
  song plays, also for downloads. If their times changed, your correction is dropped.
- **Queue** shows what plays next. Swipe a song to remove it, or tap **Edit** to
  tick several and remove them, or move them to the top or to the end. While
  editing you can also drag rows. **Clear** empties the list.

**Play next** puts music right after the current song, and **Play last** after
everything else in the queue. Both are in the menu of every song, album, artist
and playlist. In lists you can also swipe a song to the right.

When the queue ends, similar music follows. The next songs then stand under **Similar
music** in the queue, and you can remove or move them like any other. Your server
chooses them, with the help of services such as ListenBrainz or Deezer if Navidrome is
set up to ask them, as it is at first. When it knows no similar songs, others of the
same genre come instead. To have silence after the
last song, turn off **Keep playing similar music** in Settings. With repeat on, only
your own queue repeats. Without a connection nothing follows.

**Start radio**, in the menu of a song, an album or an artist, plays that and then
goes on with similar music for as long as you listen.

Shuffle and repeat sit beside the transport controls. Repeat cycles through
off, all and one. The AirPlay button picks a speaker.

**Sleep timer**, in the menu at the top right, pauses the music after a while
or at the end of the song. The time left is shown at the top of the player, and
the volume fades out during the last seconds.

Playback continues when the app is in the background. The lock screen, Control
Center and headphone buttons control it.

### When the connection drops

While a song plays, Backwater fetches the next ten and keeps them on the device
until they have played. In a tunnel the music goes on with those. They are not
downloads: they take no more than 800 MB and are deleted as the queue moves on. With
Low Data Mode on, nothing is fetched ahead.

If a song cannot go on, Backwater waits and takes it up again from the same second
when your server answers. After about twenty seconds it moves on to a song of the
queue that is on the device, if there is one. When the screen is locked and nothing
has played for a while, iOS may put the app to sleep. Then press play yourself.

### Continue on another device

When you pause, change song or edit the queue, Backwater saves the queue on your
server. Open the app on another device within a day, and a row in the place of the
mini player offers to continue from the same second: **Continue from iPhone**. Tap
it, or tap the cross to leave it. Nothing is offered while music plays.

The server keeps one queue for each user, with the 150 songs around the current
one. Other Navidrome apps that save it are offered too, under their own name. It works
without a [play history](#play-history) too.

Backwater tells the server what you played, so play counts and any scrobbling set
up in Navidrome keep working. You can turn this off with [Play history](#play-history).

## Downloads

Tap the download button on an album or a playlist, or choose **Download** from
a song menu. Downloads continue while the app is in the background.

An album need not come whole. Its download button, and **Download** in its menu, ask what you want:

- **Whole album**
- **Only stars**: the songs with a [star](#popular-songs), while the stars are on. If nobody has opened the
  album yet, Backwater finds its stars first. When there are none, it says why.
- **Only favorites**: the songs of it with a heart. Not offered while **Download favorites** is on, because
  then they come by themselves.

On the page of the album each choice says how many songs it brings and how much space they take. Where there
is nothing to choose, the download begins at once.

Choose the **Downloaded** filter to see them. The top of the list shows how much
space they use, and **Remove all** deletes the downloads from the device. The
music stays on your server.

Every album shows how many of its songs are on the device, in the library, in search and on the page of
the artist, with or without a connection. The pages of an album, an artist and a playlist show the number
too. The symbol beside it says which songs they are:

| Symbol | What is on the device |
| --- | --- |
| Check mark | The whole album or playlist. |
| Star | Of an album, only the songs with a star, as you chose. |
| Star and heart | Of an album, those with a star, as you chose, and other favorites. |
| Heart | Of an album, nothing but favorites. |
| Arrow | Any other part of it. |

An album without a symbol has no song on the device. The songs you chose for their stars stay when the stars
move later. Choose **Only stars** again to add the new ones.

As soon as one song of it is there, its page has a trash button that removes what is on the
device, however many songs that is. The rest can still be downloaded with the button beside it. To do that
with many at once, [select them](#select-several).

A lock marks favorites that stay. While **Download favorites** is on, a favorite cannot be removed from the
device, not even with **Remove all**. The number beside the lock says how many of the downloads those are. Without a number
it is all of them.
Take the heart away, or turn the setting off, and they can go like any other download. An album with a
favorite that stays is still in the library [offline](#offline), under its own artist, after you removed
its other downloads.

While something downloads, a ring in the search field shows how far it is, on every page. Tap it
to see the songs album by album, to cancel a song, an album or everything, and to try those again
that failed. The number above the library opens the same list. When a better file has replaced a song on
the server in the meantime, Backwater downloads the new one instead.

Backwater asks your server for six songs at a time, in the order of the list, so what is loading is
always at its top. A playlist arrives album by album too. The others wait in line. When you leave the
app, it hands the next 48 to iOS: twelve begin at once and the others one after another. When the
server breaks off, the line stands still for a few seconds, longer each time, and then goes on by
itself.

When a download does not fit on the device, Backwater says so before it begins, with the space it needs
and the space there is. You can leave it, or tap **Download anyway**: what fits arrives, and the rest
waits in the line until there is room. While something waits for that, the ring shows an exclamation mark
and the list says how much is missing. Backwater keeps 300 MB free for the system. The size of songs that
your server converts is an estimate.

Tap the download button in **Favorites**, or turn on **Download favorites** in
Settings, to keep them on the device: from then on a heart also downloads the
song. When you take the heart away, the
download is removed at the next sync, unless you downloaded it yourself, for example for its star, a
downloaded playlist needs it, or its album is complete on the device. An album
with a check mark stays whole. A favorite whose download you cancel while it is on its way does
not come back on its own. Tap the download button in Favorites to get it again. The trash button in
Favorites turns the setting off and removes what it brought. Songs that you downloaded yourself stay.

When you change the server address, everything on the device stays, whatever the
favorites on the new server are.

Downloaded files are kept out of device backups.

### Offline

When the server cannot be reached, Backwater shows only what is on the device
and says so at the top of the screen. You can also turn on **Offline mode** in
Settings to stay on downloads on purpose, for example to save mobile data.

## Siri and Shortcuts

Tap **Use with Siri** in Settings and allow it. Then ask, for example:

- "Hey Siri, play Marea Bassa on Backwater"
- "Hey Siri, play the album Field Recordings on Backwater"
- "Hey Siri, play my playlist Slow Mornings on Backwater"
- "Hey Siri, play jazz on Backwater"

An artist or a genre plays shuffled, an album or a playlist in its order. Without a
name, the music goes on from where it was. Siri needs to learn the names of your
artists and playlists, which can take a while after you turn it on. Hey Siri works
in the car too.

The app you build yourself needs a paid developer account for this. See
[Development](development.md#siri-the-widget-and-the-watch).

The Shortcuts app has these actions, which also work while Backwater is closed:

- **Play music**: an artist, an album, a playlist or a song, now, after this song or at the
  end of the queue
- **Download music**
- **Create a playlist** and **Add to a playlist**
- **Play or pause** and **Next song**
- **Do what an assistant asked**, for an automation that
  [starts Backwater when it is closed](assistants.md#start-backwater-when-it-is-closed)

You can give them to the Action button, use them in an automation, or say "Hey Siri,
download Field Recordings in Backwater". This knows your playlists and newest albums by
name, and asks for the others. From iOS 27.3 the actions are also offered to Siri, which may
choose one by itself when your words fit.

## Assistants

An assistant such as Claude, Codex or Muse can search your music, make playlists, and play, pause, stop or
download on your iPhone from another device. See [Assistants](assistants.md).

## Widget

![The small widget, and three screens of the watch app](assets/screenshots/widget-watch.png)

Touch and hold the Home Screen, tap **Edit**, then **Add Widget**, and look for
Backwater. The small one shows the cover and a play button, the medium one also skips to
the next song. A round one with only the play button fits under the clock of the
Lock Screen. When nothing was playing, the button starts your favorites.

## Apple Watch

The watch app installs with the iPhone app, or from the Watch app on the iPhone.
Open Backwater on the iPhone once, so that the watch gets your server.

**What plays on the iPhone** is the row marked **On iPhone**. It opens the cover with
play, previous and next, and the Digital Crown sets the volume.

**Music on the watch** plays without the iPhone. Tap **Add music**, then a playlist,
your favorites or an album. The newest albums are listed, and the search finds the
others. The watch downloads the files from your server over Wi-Fi, in their original
quality, also while your wrist is down. It goes much faster on the charger. An album
of large files can take a few hundred megabytes.

Tap an album or a playlist to play it, then choose your headphones. Playlists and
favorites follow the changes you make elsewhere. **Remove from this watch**
frees the space. If something does not fit, the watch asks before it begins.

Songs played from the watch count in your [play history](#play-history), unless you turned
it off on the iPhone. Away from the server, the watch remembers what you played and
reports it the next time you open its app with a connection.

The watch uses the server that is in use on the iPhone. With [more than one](#more-than-one-server),
the music of each stays on the watch. When you sign out on the iPhone, the watch
deletes the music of that server too.

## Settings

Everything is on one page. Only your server opens another one, because an address and a
password have to be typed.

| Row | What it does |
| --- | --- |
| Your server | Shows the address in use, and whether it is the home or the remote one. Tap it to change the addresses or the password without signing out, so your downloads stay. **Add another server** and **Sign out** are there too. |
| Switch to … | Changes to another server that you are signed in to. See [below](#more-than-one-server). |
| Sync now | Reads the library again, and says when that last happened. |
| Offline mode | Shows and plays only what is on the device. |
| Play history | Counts what you play and shows the rows made from it. See [above](#play-history). |
| Quality on Wi-Fi, on mobile data | Fixed on **Original** when your server does not [convert music](#quality). |
| Equalizer | Off, a ready-made sound, or your own. See [below](#equalizer). |
| Keep playing similar music | What happens when the [queue](#the-player) ends. |
| Even volume | Brings songs to about the same loudness. See [below](#even-volume). |
| Use with Siri | Asks for permission. The row goes away once you have chosen. See [Siri and Shortcuts](#siri-and-shortcuts). |
| Theme | Follow the system, or always light or dark. |
| Albums | The [size of the covers](#cover-size), or a plain list. |
| Size of the lyrics | How large the words are in the player. |
| Popular songs | Stars on the songs of an album that people play most. Off at first. See [below](#popular-songs). |
| Rate Your Music | A link on the pages of artists and albums, and in the menu of the player. See [below](#rate-your-music). |
| Downloads | Their quality, **Download favorites**, downloads on mobile data, and a button to remove every download. |
| Covers and library data | A button to get every cover again, and one to clear the cache, with its size. |

The order of albums, artists and playlists is not here, because you set it where you see
it: in the [line below the titles](#order) or above the songs of a playlist.

### More than one server

Tap your server in Settings, then **Add another server**. The new one opens at once, and
the others are in Settings, below the one in use. Tap **Switch to** to change.

Each server keeps its own downloads, queue, favorites on the device and timing of the lyrics. What
you did offline is sent when you use that server again, and downloads that were under
way go on then. Quality, theme and the other settings are the same for all.

**Sign out** removes only the server in use, with its downloads, and the next one opens.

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

An artist without a picture on the server shows the cover of one of their albums.

**Clear cache** only frees space. It removes the covers and the saved library data, which
come back from your server, and leaves your downloads alone. You do not need it to save
space: covers never take more than 500 MB, and those you have not seen for the longest
time go first.

### Equalizer

Choose a ready-made sound, or **Custom** to make your own. Ten bands then appear, from
32 Hz to 16 kHz, and each can be dragged up or down by up to 12 dB. They begin with the
sound you had before. You hear the change while the song plays, and it also works in the
car, over AirPlay and for downloads. Your own sound is kept when you try another one.

Raising a band makes everything a little quieter by the same amount, so that loud
passages do not distort. **Off** plays the file as it is.

The equalizer belongs to the device, because headphones and speakers differ. The watch
has none.

### Songs without gaps

Songs follow each other without a pause, and an album that was recorded in one go, like a
concert, sounds like one recording. There is nothing to turn on. It works with every
format, also between songs of different formats.

### Even volume

Recordings are not equally loud, so a new album can sound twice as loud as an old
one. **Even volume** turns the loud ones down. Turn it on if you often reach for
the volume between songs. Leave it off to hear every file as it is.

It reads the ReplayGain tags in your files. While an album plays in its own order
it is lowered as a whole, so quiet songs stay quieter than loud ones. In a mix,
each song is lowered on its own.

Songs without tags are lowered by 8 dB, which is what a typical modern recording
needs. For an accurate result, add ReplayGain tags to your files. The app cannot
make a quiet song louder than its file.

### Popular songs

Turn this on and a small star appears beside the songs of an album that people play
most. Up to three songs get one:

- First come the songs that stand out, with at least 100 plays and half as many
  again as the middle song of the album.
- On an album where none does, the most played song gets the star, together with
  any that comes within 10% of it. It needs at least 10 plays. This also holds for
  singles and short records.

The numbers come from [ListenBrainz](https://listenbrainz.org), an open record of
what its users listen to. You need no account there, and Backwater sends no password.
It asks for the numbers when you open or download an
album. It uses the answer for a month, and then asks again the next time you open
the album. An album without any star is asked for again every time you open it. To
ask at once, choose **Recalculate stars** in the menu of the album. Apart from this and the [link to Rate Your Music](#rate-your-music), the app talks only to your server. The [privacy policy](privacy.md#popular-songs) says what is sent.

Without a connection you see the stars of the albums you have downloaded, and of
those you have opened before. When you turn the switch on, albums that are already
downloaded get their stars too.

While Backwater waits for the numbers, the page of the album says **Finding the
stars…**. When an album gets none, the page says **Stars not calculated** and why:

| Reason | What it means |
| --- | --- |
| Songs not recognized | ListenBrainz and MusicBrainz do not know enough of the songs. |
| Few plays on ListenBrainz | Even the most played song has fewer than 10 plays. |
| No connection | You are offline, and the numbers for this album are not on the device. |
| The service does not answer | ListenBrainz or MusicBrainz is busy or down. Open the album again later. |

**Stars not updated** means that you asked to recalculate them and there was no
answer. The stars you see are the ones from before.

Songs are recognized by the MusicBrainz recording in their tags, which programs
like MusicBrainz Picard write. If more than one song in five has none, Backwater
looks the album up by the names of the artist, the album and its songs. If most are
not recognized, for example because your edition has its titles in another language,
it asks [MusicBrainz](https://musicbrainz.org), which knows the titles of every
edition. Songs that are still missing are searched for one by one. All this can take
a few seconds the first time. When more than two songs in five stay unknown, the
album gets no stars. MusicBrainz sometimes lists one song under several recordings,
so now and then a well-known song is missing its star.

### Rate Your Music

The page of an artist or an album has a link to [Rate Your Music](https://rateyourmusic.com)
below its buttons, for the rating, the reviews and what to hear next. Tap it and the page
opens over the app, so you are back as soon as you close it. In the player the link is in the
menu at the top right, for the album and for the artist. Turn it off in the settings if you
do not want it.

The rating itself is not shown in Backwater, because Rate Your Music does not offer it to
other apps.

The address comes from [MusicBrainz](https://musicbrainz.org), which Backwater asks when you
tap the link, without an account. It finds the most with the MusicBrainz identifiers in your
files, which programs like MusicBrainz Picard write. Without them Backwater looks for the
names. The first tap can take a few seconds. After that Backwater knows the answer for a
month. See the [privacy policy](privacy.md#rate-your-music).

When MusicBrainz does not know the page, or is too busy to answer, the link opens a search
on the site. Remarks such as "(Deluxe Edition)" are left out of it. If you know the right
page, you can add it to MusicBrainz, and everybody gets the link.

### Quality

**Original** plays the file exactly as it is on your server. Formats the device
cannot play are converted by the server automatically. **High**, **Medium** and
**Low** ask the server for MP3 at 320, 192 or 128 kbps, which uses less data.

Converting needs ffmpeg on the server, and some servers have it turned off to save
work. Backwater checks once a day. When the server does not convert, everything
plays in its original quality and Settings says so instead of offering a choice.
After you turn it on, tap **Sync now** and the choice comes back. Until then, songs
in a format the device cannot play, such as Ogg or Opus, do not play.

## On the Mac

The Mac app has the same screen in a window. The **Playback** menu has keyboard
shortcuts:

| Action | Shortcut |
| --- | --- |
| Play or pause | ⇧⌘P |
| Next | ⌘→ |
| Previous | ⌘← |
| Shuffle | ⇧⌘S |
| Repeat | ⇧⌘R |
| Search | ⌘F |
