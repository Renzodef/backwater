package app.backwater.core

/** A song that has no identifier, with the names it has in the library. */
data class SongName(val title: String, val artist: String)

/**
 * Files, shops and MusicBrainz rarely agree on case, accents, guests and remarks in brackets.
 * This finds the other ways to write a name, and tells whether two names mean the same song.
 */
internal object SongNames {
    data class Spelling(val artist: String, val title: String)

    /** What a search found. */
    data class Candidate(val recording: String, val title: String, val artist: String, val album: String?)

    private val guestInBrackets = Regex("""\s*[(\[]\s*(?:feat\.?|ft\.?|featuring|with)\s+([^)\]]*)[)\]]""", RegexOption.IGNORE_CASE)
    private val guestAtTheEnd = Regex("""\s+(?:feat\.?|ft\.?|featuring)\s+(.*)$""", RegexOption.IGNORE_CASE)
    private val remark = Regex("""\s*[(\[][^()\[\]]*[)\]]""")
    private val and = Regex("""\s+and\s+""", RegexOption.IGNORE_CASE)
    private val betweenWords = Regex("""[^\p{L}\p{N}]+""")

    /** ListenBrainz gives up on longer questions. */
    private const val LONGEST_SEARCH = 9

    fun words(name: String): Set<String> =
        LibrarySort.fold(name).filter { it !in "'’‘`´" }.split(betweenWords).filter { it.isNotEmpty() }.toSet()

    /** How many words two names share, from 0 to 1. */
    fun likeness(one: String, other: String): Double {
        val left = words(one)
        val right = words(other)
        if (left.isEmpty() || right.isEmpty()) return 0.0
        return 2.0 * left.intersect(right).size / (left.size + right.size)
    }

    /** "Low Tide (feat. Ines Morrow)" is "Low Tide" with "Ines Morrow". */
    fun withoutGuest(title: String): Pair<String, String?> {
        val guest = (guestInBrackets.find(title) ?: guestAtTheEnd.find(title))?.groupValues?.get(1)
        return title.replace(guestInBrackets, "").replace(guestAtTheEnd, "").trim() to guest
    }

    /** "Low Tide (Album Version (Explicit))" is "Low Tide". A title that is all in brackets stays. */
    fun withoutRemarks(title: String): String {
        var result = title
        while (true) {
            val shorter = result.replace(remark, "").trim()
            if (shorter.isEmpty() || shorter == result) return result
            result = shorter
        }
    }

    /** The ways this song may be written on MusicBrainz, the one from the library first. */
    fun spellings(song: SongName, albumArtist: String): List<Spelling> {
        val (title, guest) = withoutGuest(song.title)
        val artists = mutableListOf(albumArtist, song.artist)
        // Navidrome joins several artists with a comma, MusicBrainz names the guests after "feat.".
        if (", " in song.artist) {
            artists += song.artist.replaceFirst(", ", " feat. ")
            artists += song.artist.substringBefore(", ")
        }
        val result = artists.flatMap { listOf(Spelling(it, song.title), Spelling(it, title)) }.toMutableList()
        if (guest != null) result += Spelling("$albumArtist feat. ${guest.replace(and, " & ")}", title)
        result += Spelling(albumArtist, withoutRemarks(title))
        return result.filter { it.title.isNotEmpty() }.distinct()
    }

    /** What to search for. The album helps when a song has many versions, but makes the question a slow one. */
    fun searches(song: SongName, albumArtist: String, album: String): List<String> {
        val title = withoutRemarks(withoutGuest(song.title).first)
        if (words(title).isEmpty()) return emptyList()
        val short = "$albumArtist $title"
        val long = "$short $album"
        return if (long.split(' ').count { it.isNotEmpty() } <= LONGEST_SEARCH) listOf(short, long) else listOf(short)
    }

    /** A search also brings covers, concerts and songs with a similar name. Only the same artist, title and album count. */
    fun best(candidates: List<Candidate>, song: SongName, albumArtist: String, album: String): Candidate? {
        val artists = listOf(albumArtist, song.artist).map(::words).filter { it.isNotEmpty() }
        val title = withoutGuest(song.title).first
        return candidates.mapNotNull { candidate ->
            val credit = words(candidate.artist)
            if (artists.none(credit::containsAll)) return@mapNotNull null
            val sameAlbum = likeness(candidate.album.orEmpty(), album)
            val other = withoutGuest(candidate.title).first
            val sameTitle = maxOf(likeness(other, title), likeness(withoutRemarks(other), withoutRemarks(title)))
            if (sameAlbum > 0.6 && sameTitle > 0.5) candidate to sameAlbum + sameTitle else null
        }.maxByOrNull { it.second }?.first
    }

    /** The song on this album, with the same song on other albums: ListenBrainz may count its plays under any of them. */
    fun recordings(candidates: List<Candidate>, song: SongName, albumArtist: String, album: String): Set<String> {
        val best = best(candidates, song, albumArtist, album) ?: return emptySet()
        val title = words(song.title)
        val credit = words(best.artist)
        val others = candidates.filter { words(it.title) == title && words(it.artist) == credit }
        return (others + best).map { it.recording.lowercase() }.toSet()
    }
}
