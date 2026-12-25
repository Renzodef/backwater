# Design notes

A backwater is still water beside a river, away from the main stream. The
interface tries to feel like that: calm, a little out of the way, and never
louder than the music.

## Principles

- **Ink and paper.** A warm off-white and a near-black, each with one raised
  surface tone. No pure white, no pure black.
- **One accent.** A muted sea green, used only for the current item and for links.
- **Serif titles.** New York for display type, the system sans for everything else.
- **Small labels instead of big chrome.** Uppercase eyebrows with wide tracking
  mark sections.
- **Artwork is the colour.** Covers are the only saturated thing on screen.
  Pages borrow a soft tint from them.
- **Steady numbers.** Durations and counts use monospaced digits, so they do
  not jitter.
- **Few shapes.** Artwork corners are 6 pt. Controls are capsules. The dock is
  one floating glass slab.
- **Quiet motion.** Critically damped springs. Nothing bounces.

## Structure

- **One screen, no tabs.** Home, Library and Search used to be three places for
  the same albums. Now the library is the first thing you see, and the search field
  is under your thumb in the dock with the mini player.
- **Zoom instead of pages.** The same albums go from two large covers to a wall
  of them. Large covers read as one grid. Small ones are divided by month, year
  or letter, because without names you need to know where you are.
- **No list of every song.** Nobody scrolls through thousands of titles. Search
  finds one, albums and playlists hold the rest, and songs with a heart are a
  playlist that is always there.
- **One kind of heart.** Only songs have one, because it does something: it puts the
  song in a playlist.
- **Filters instead of folders.** Downloads and unheard albums are ways to look at
  the library, so they combine with each other, with the order and with search.
  There are only three. An order by year and its scale lead to a decade faster than
  a filter for it.
- **One place for each choice.** Orders are set where you see them, everything else
  is in Settings. Settings is a single page. Only the server opens another one,
  because an address and a password have to be typed.
- **Nothing to arrange.** What depends on the server shows itself when it is there,
  like the rows made from the play history. What the server cannot do is said
  once, without a switch that has no effect.
- **Always another way.** Everything a pinch or a long press does is also in a
  menu or in Settings, for VoiceOver, for a mouse, and for hands that do not pinch.
- **iPad and Mac.** The same single screen, without a sidebar that would only repeat
  the titles. The player and the search field share the dock, as on the phone.
- **The player is always dark** and takes its colours from the artwork.

## Accessibility

- Text uses Dynamic Type styles throughout.
- Touch targets are at least 44 pt.
- The scrubber is an adjustable element. Icon buttons carry labels.

## What it is not

Backwater does not copy the look of another music app. If a screen starts to
resemble one, that is a reason to change it.
