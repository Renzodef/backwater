package app.backwater.core

import kotlin.time.Clock
import kotlin.time.Duration.Companion.days
import kotlin.time.Instant
import kotlinx.serialization.Serializable

/** How often the songs of an album are played, and when that was asked. */
@Serializable
data class ListenCounts(val listens: Map<String, Int> = emptyMap(), @Serializable(InstantSerializer::class) val checked: Instant? = null) {
    val isRecognized: Boolean get() = UNRECOGNIZED !in listens

    fun covers(keys: List<String>): Boolean = keys.all(listens::containsKey)

    fun isFresh(now: Instant = Clock.System.now()): Boolean = checked != null && now - checked < LIFETIME

    companion object {
        val LIFETIME = 30.days
        /** Stands among the titles of an album whose songs are not known well enough to compare them. */
        const val UNRECOGNIZED = ""

        fun now(listens: Map<String, Int>) = ListenCounts(listens, Clock.System.now())

        /** For an album that cannot be compared. */
        fun nothing() = now(mapOf(UNRECOGNIZED to 0))
    }
}

/** Picks the songs that stand out on their own album. Where everything is played alike, picks the first one and those close to it. */
object PopularSongs {
    private const val LIMIT = 3
    private const val MINIMUM_LISTENS = 100
    private const val TIMES_THE_MEDIAN = 1.5
    /** Fewer plays than this say more about one listener than about the song. */
    private const val MINIMUM_FOR_FIRST = 10
    private const val CLOSE_TO_FIRST = 0.9
    /** So many different titles make an album recognizable. A shorter one needs all of its titles to be different. */
    private const val MINIMUM_TITLES = 4
    private const val MINIMUM_SHARE = 0.8
    /** A song that cannot be found even by searching is hardly a famous one, so fewer are enough. */
    internal const val MINIMUM_SHARE_BY_NAME = 0.6

    private val identifier = Regex("[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}")

    /** How the songs of an album are told apart: by the recording in their tags or, without enough tags, by their names. */
    sealed interface Comparison {
        /** What the counts are stored under. */
        val keys: List<String>

        data class Recordings(override val keys: List<String>) : Comparison

        data class Names(val names: List<SongName>, val artist: String, val album: String) : Comparison {
            override val keys: List<String> get() = names.map { it.title }
        }
    }

    /** The MusicBrainz recording, when the tag of the file holds a single valid one. */
    fun recording(song: Song): String? = song.musicBrainzId?.takeIf(identifier::matches)?.lowercase()

    /** What to ask for. Null when there is nothing to recognize the songs by. */
    fun comparison(songs: List<Song>, album: Album): Comparison? {
        if (songs.isEmpty()) return null
        val known = songs.mapNotNull(::recording)
        if (isEnough(known.size, songs.size)) return Comparison.Recordings(known.distinct().sorted())
        val artist = album.artist
        if (artist.isNullOrEmpty() || album.name.isEmpty()) return null
        val names = songs.filter { it.title.isNotEmpty() }.distinctBy { it.title }.map { SongName(it.title, it.artist?.takeIf(String::isNotEmpty) ?: artist) }
        if (names.size < minOf(MINIMUM_TITLES, songs.size)) return null
        return Comparison.Names(names.sortedBy { it.title }, artist, album.name)
    }

    internal fun isEnough(known: Int, all: Int, share: Double = MINIMUM_SHARE): Boolean = known >= share * all

    fun pick(songs: List<Song>, comparison: Comparison, listens: Map<String, Int>): Set<String> {
        class Counted(val id: String, val key: String, val listens: Int)
        // A name that comes twice, like an interlude, counts once.
        val counted = songs.mapNotNull { song ->
            val key = if (comparison is Comparison.Recordings) recording(song) else song.title
            key?.let { Counted(song.id, it, listens[it] ?: 0) }
        }.distinctBy { it.key }
        if (counted.isEmpty()) return emptySet()
        val sorted = counted.map { it.listens }.sorted()
        val middle = sorted.size / 2
        val median = if (sorted.size % 2 == 0) (sorted[middle - 1].toDouble() + sorted[middle]) / 2 else sorted[middle].toDouble()
        val standing = counted.filter { it.listens >= MINIMUM_LISTENS && it.listens >= TIMES_THE_MEDIAN * median }
        val first = sorted.last()
        val close = counted.filter { first >= MINIMUM_FOR_FIRST && it.listens >= CLOSE_TO_FIRST * first }
        return standing.ifEmpty { close }.sortedByDescending { it.listens }.take(LIMIT).map { it.id }.toSet()
    }
}
