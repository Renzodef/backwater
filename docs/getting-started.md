# Getting started

## What you need

- An iPhone or iPad with iOS 26, or a Mac with macOS 26.
- A [Navidrome](https://www.navidrome.org) server you can reach from the device.
- Your Navidrome username and password.

Get Backwater for iPhone and iPad from the [App Store](https://apps.apple.com/app/id6850771382).
For the Mac, or for the newest version, build it from source as described in the
[README](../README.md#quick-start).

## Connecting

The first screen asks for your server and your account.

| Field | What to type |
| --- | --- |
| Server address | The address you use to reach Navidrome from outside your home, for example `https://music.example.com`. |
| Home network address | Optional. Tap **Add a home network address** to show it. The address of the same server inside your home network, for example `192.168.1.20:4533`. |
| Username | Your Navidrome username. |
| Password | Your Navidrome password. |

Tap **Connect**. Backwater checks the address, signs in and loads your library.

You can leave out the scheme. The server address is then treated as HTTPS and
the home network address as HTTP.

### Why two addresses

Many people reach their server through a public address when they are out and
through a local address at home. With both filled in, Backwater tries the home
address first each time the network changes, and falls back to the public one
after a couple of seconds. At home the music never leaves your network. Away
from home you do not have to change anything.

If you only have one address, fill in the first field and leave the second empty.

### A server behind a sign-in page

Some people put a gate in front of their server, such as Cloudflare Access. An app
cannot fill in its sign-in page, but the gate can let it through when it sends the
right headers.

1. In Cloudflare, create a service token and add a policy with the action **Service
   Auth** for it to the application that protects Navidrome.
2. Tap **Connect** in Backwater. The gate answers instead of your server, and **Add a
   proxy header** appears. Tap it twice.
3. Type `CF-Access-Client-Id` and `CF-Access-Client-Secret`, each with its value, and
   connect again.

Other gates work the same way with headers of their own. Later you find the headers in
Settings, when you tap your server. Backwater keeps them in the system keychain and
sends them to the server address only, not to the home network address.

### Plain HTTP

iOS and macOS allow plain HTTP only for addresses on the local network. A
server on the internet must use HTTPS.

The first time Backwater talks to a local address, the system asks for
permission to find devices on your local network. Allow it, or the home
address will not work.

## The demo server

Tap **Try the public demo server** to sign in to the demo that the Navidrome
project runs for everyone. It is a good way to look around. It is shared and
reset regularly, so playlists and favorites you make there do not last.

## Your password

Backwater does not store your password. When you sign in it derives a salted
token, which is what the Subsonic API uses, and keeps that token in the system
keychain. Signing out deletes it.

## Signing out

Open **Settings**, tap your server and choose **Sign out**. Downloads on the device are removed.
Nothing changes on your server. You do not have to sign out to use a second server: see
[More than one server](using-backwater.md#more-than-one-server).
