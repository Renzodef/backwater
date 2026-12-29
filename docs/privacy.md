# Privacy policy

Last updated: 27 December 2026

Backwater is a music player for a Navidrome server that you choose. The people
who make Backwater do not receive any data from it. There is no analytics, no
advertising, no tracking and no Backwater account.

## What stays on your device

- The addresses of your server, your username and a salted token made from your
  password. The token is in the system keychain. The password is not stored.
- Headers for a gate in front of your server, if you add any. They are in the keychain
  too.
- Copies of your library, covers and lyrics, the music you download, the queue
  and your settings.
- How much space the device has left. Backwater looks before a download and tells only you.

Signing out removes the account, the token, the downloads and the stored copies
of your library. Deleting the app removes its files as well.

## What goes to your server

Backwater sends requests to the server you type in, and nowhere else unless you
turn on [Popular songs](#popular-songs) or open a link to [Rate Your Music](#rate-your-music). They contain your username and the
token, and what the feature needs: what you play, search and download, your
playlists and your hearts. Unless you turn off **Play history** in the settings,
Backwater also reports the songs you play. If you use more than one server, each gets only
what you do while you use it.

When the queue ends, Backwater asks your server for similar songs. To find them, the server
may ask a service such as ListenBrainz or Deezer, as it is set up to. You can turn this off with
**Keep playing similar music**.

Backwater saves your queue there too, so that you can go on with it on another device.
With the queue goes the kind of device, such as "iPhone", and four random characters
that tell two of the same kind apart.

Whoever runs the server decides what it stores and whether it passes anything
on. To see or delete that data, ask them.

The demo server that you can try from the first screen belongs to the Navidrome
project. It is public, so do not put anything personal there.

## Popular songs

From version 1.1, the settings have a switch called **Popular songs**. It is off
until you turn it on. While it is on, Backwater asks
[ListenBrainz](https://listenbrainz.org), a service of the MetaBrainz Foundation,
how often the songs of an album are played.

It asks when you open or download an album, and once for each album that is already
downloaded. The request contains the public MusicBrainz identifiers of the songs and
the name and version of the app. When the files do not have those identifiers, the
request contains the names of the artists, the album and its songs instead, and
names that are not recognized are searched for one by one. When most songs of an
album stay unknown, Backwater also asks [MusicBrainz](https://musicbrainz.org), a
service of the same foundation, and sends it the names of the artist, the album and its songs.

Both are asked without an account or a password. Like any website, they also see
your IP address. They do not get your username, your server address or what you
play, and Backwater sends no cookies. What they do with requests is in the
[MetaBrainz privacy policy](https://metabrainz.org/privacy).

The answers are kept on your device, with the copy of your library and with your
downloads. After a month Backwater asks again when you open the album.
Turn the switch off and the requests stop.

## Rate Your Music

The pages of artists and albums, and the menu of the player, have a link to Rate Your
Music. Nothing is sent before you tap it.

When you do, Backwater asks [MusicBrainz](https://musicbrainz.org) for the address of the
artist or the album on that site. The request contains the public MusicBrainz identifier
from your files or, when there is none, the name of the artist and of the album, or of some
albums of the artist. MusicBrainz does not get an account, your username or your server
address, and Backwater sends no cookies. Like any website, it sees your IP address, and the
name and version of the app. Backwater keeps the answer on your device and uses it for a
month.

Then the page opens in a browser. When MusicBrainz does not know it, or does not answer in
time, a search with the name opens instead. What happens there is up to the site, and
Backwater does not see it. The link goes away when you turn it off in the settings.

## Siri

If you allow Backwater to work with Siri, it gives the system the names of your
artists and playlists, so that Siri can recognize them. Apple handles them, and what
you ask Siri, under [its privacy policy](https://www.apple.com/legal/privacy/).
Signing out removes the names. You can withdraw the permission in the system settings.

The Shortcuts app and Siri also get the names of your playlists and newest albums, to offer them
in the actions of Backwater. They stay on the device unless you use them with Siri.

## Assistants

You can connect an assistant to your music server with the [small server](assistants.md) in
the source code. It runs on your own computer and talks to your music server only, unless you
turn on notifications. The
assistant that you connect gets what it asks for, such as the names of artists, albums and
playlists, and handles it under its own privacy policy.

What you want to play or download waits on your music server, where your account alone can read
it, and Backwater looks for it there. When an assistant pauses, skips or stops the music, Backwater leaves
the result and the current song there too, until you sign out. If you never connect an assistant, there is nothing
to find.

A notification can wake Backwater when it is closed. This is off until you set it up. It goes
through Apple's push service, or through one that you choose, such as ntfy.sh, and says only that an assistant asked for
music or controls it. The service sees when that happens and the internet address of your computer, but no names of music and
nothing about your account.

Apple's service needs a token, which is an address for Backwater on one device. The app asks Apple for it only
after your own server said that it wants to send notifications. It keeps the token on your music server,
where your account alone can read it, and removes it when you sign out.

## Widget and Apple Watch

The widget shows the title, the artist and the cover of the last song. The app hands
them over through the keychain of the device.

The watch app gets the addresses of your server, your username, the token and any headers from
your iPhone, directly from one device to the other, and keeps them in its own
keychain. After that it asks your server by itself. The music you put on the watch
stays there until you remove it or sign out on the iPhone.

## Microphone and speech

Voice search uses the microphone only while you are searching by voice. Speech
is recognized on the device when the system supports it for your language.
Otherwise the system sends the audio to Apple, under
[Apple's privacy policy](https://www.apple.com/legal/privacy/). Backwater does
not record or keep the audio. You can withdraw the permission in the system
settings, and everything except voice search keeps working.

## Children

The people who make Backwater collect no data from anyone, children included.

## Changes and questions

Changes to this page are listed in its
[history](https://github.com/Renzodef/backwater/commits/main/docs/privacy.md).
For questions, open an [issue](https://github.com/Renzodef/backwater/issues).
