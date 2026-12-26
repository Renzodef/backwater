# Privacy policy

Last updated: 26 December 2026

Backwater is a music player for a Navidrome server that you choose. The people
who make Backwater do not receive any data from it. There is no analytics, no
advertising, no tracking and no Backwater account.

## What stays on your device

- The addresses of your server, your username and a salted token made from your
  password. The token is in the system keychain. The password is not stored.
- Copies of your library, covers and lyrics, the music you download, the queue
  and your settings.

Signing out removes the account, the token, the downloads and the stored copies
of your library. Deleting the app removes its files as well.

## What goes to your server

Backwater sends requests to the server you type in, and nowhere else unless you
turn on [Popular songs](#popular-songs) or open a [link to another site](#links-to-other-sites). They contain your username and the
token, and what the feature needs: what you play, search and download, your
playlists and your hearts. Unless you turn off **Play history** in the settings,
Backwater also reports the songs you play.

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

## Links to other sites

The pages of artists and albums, and the menu of the player, have links to other sites,
such as Rate Your Music. Nothing is sent before you tap one.

When you do, Backwater asks [MusicBrainz](https://musicbrainz.org) for the address of the
artist or the album on that site. The request contains the public MusicBrainz identifier
from your files or, when there is none, the name of the artist and of the album, or of some
albums of the artist. For Wikipedia, Backwater also asks
[Wikidata](https://www.wikidata.org) which article belongs to them. Neither gets an
account, your username or your server address, and Backwater sends no cookies. Like any
website, they see your IP address, and the name and version of the app. Backwater keeps the
answer on your device and uses it for a month.

Then your browser, or the app of that site, opens the page. When MusicBrainz does not know
the page, or does not answer in time, it opens a search with the name instead. What happens
there is up to the site. The links go away when you turn off every site in the settings.

## Siri

If you allow Backwater to work with Siri, it gives the system the names of your
artists and playlists, so that Siri can recognize them. Apple handles them, and what
you ask Siri, under [its privacy policy](https://www.apple.com/legal/privacy/).
Signing out removes the names. You can withdraw the permission in the system settings.

## Widget and Apple Watch

The widget shows the title, the artist and the cover of the last song. The app hands
them over through the keychain of the device.

The watch app gets the addresses of your server, your username and the token from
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
