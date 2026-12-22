# Design notes

Risacca means undertow in Italian: the pull of the water going back out. The interface tries
to stay out of the way in the same manner.

## Principles

- Ink and paper. A warm off-white and a near-black, each with one raised surface tone.
- One accent, a muted sea green, used only for the current item and for links.
- Serif display type (New York) for titles. System sans for everything else.
- Small uppercase eyebrows with wide tracking instead of large section chrome.
- Artwork is the only saturated thing on screen. Pages borrow a soft tint from it.
- Numbers use monospaced digits so durations and counts do not jitter.
- Artwork corners are 6 pt. Controls are capsules. The dock is one floating glass slab.
- Motion uses critically damped springs. Nothing bounces.

## Structure

- Phone: three text tabs (Home, Library, Search) in a floating dock that also holds the mini player.
- iPad and Mac: a sidebar, a detail column and a player bar along the bottom.
- Screen actions sit next to the page title, not in a system toolbar.
- Filter and search fields are plain hairline fields inside the page.
- Now Playing is always dark and takes its colours from the artwork.

## Accessibility

- Text uses Dynamic Type styles throughout.
- Touch targets are at least 44 pt.
- The scrubber is an adjustable element. Icon buttons carry labels.
