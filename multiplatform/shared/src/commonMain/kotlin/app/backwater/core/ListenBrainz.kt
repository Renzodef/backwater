package app.backwater.core

import kotlin.coroutines.coroutineContext
import kotlin.time.Duration
import kotlin.time.Duration.Companion.hours
import kotlin.time.Duration.Companion.minutes
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeMark
import kotlin.time.TimeSource
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import kotlinx.serialization.DeserializationStrategy
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationStrategy
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json

/**
 * Asks ListenBrainz how often songs are played. It gets their identifiers, or their names when they have none,
 * and nothing about the user or the server. MusicBrainz, its sister service, helps with albums it does not recognize.
 */
class ListenBrainz(
    /** ListenBrainz allows one call per second and wants to know which app is calling. */
    private val userAgent: String,
    private val transport: HttpTransport,
    private val pace: Duration = 1.seconds,
) {
    /** One question at a time, away from the screen: an answer can be long. */
    private val thread = Dispatchers.Default.limitedParallelism(1)
    private var lastCall: TimeMark? = null
    /** By address, because the questions go to different places. */
    private val pausedUntil = mutableMapOf<String, TimeMark>()

    /** Null when there is no complete answer. After a refusal it stays quiet for a while instead of asking again. */
    suspend fun listens(comparison: PopularSongs.Comparison): Map<String, Int>? = withContext(thread) {
        when (comparison) {
            is PopularSongs.Comparison.Recordings -> listens(comparison.keys)
            is PopularSongs.Comparison.Names -> listens(comparison)
        }
    }

    private suspend fun listens(comparison: PopularSongs.Comparison.Names): Map<String, Int>? {
        val names = comparison.names
        val found = recordings(names, comparison.artist, comparison.album) ?: return null
        val none = names.associate { it.title to 0 }
        // With too many songs unknown the others prove little, so nothing stands out.
        if (!PopularSongs.isEnough(found.size, names.size, PopularSongs.MINIMUM_SHARE_BY_NAME)) return none + (ListenCounts.UNRECOGNIZED to 0)
        val counts = listens(found.values.flatten().distinct().sorted()) ?: return null
        return none + found.mapValues { (_, recordings) -> recordings.sumOf { counts[it] ?: 0 } }
    }

    private suspend fun listens(recordings: List<String>): Map<String, Int>? {
        val result = mutableMapOf<String, Int>()
        for (batch in recordings.chunked(BATCH)) {
            val answers = ask(POPULARITY, Question.serializer(), Question(batch), ListSerializer(Answer.serializer())) ?: return null
            val counts = answers.groupBy { it.recording.lowercase() }.mapValues { (_, same) -> same.maxOf { it.listens ?: 0 } }
            for (recording in batch) result[recording] = counts[recording] ?: 0
        }
        return result
    }

    /** The recordings behind each title. Songs that nobody knows are left out. */
    private suspend fun recordings(names: List<SongName>, artist: String, album: String): Map<String, Set<String>>? {
        val result = lookUp(names, artist, album)?.mapValuesTo(mutableMapOf()) { setOf(it.value) } ?: return null
        fun missing() = names.filter { it.title !in result }
        fun isEnough() = PopularSongs.isEnough(result.size, names.size, PopularSongs.MINIMUM_SHARE_BY_NAME)
        if (missing().size > SEARCH_LIMIT) return result
        var isAnswered = true
        if (!isEnough()) {
            val editions = editions(album, artist, missing())
            if (editions == null) isAnswered = false
            else for (name in missing()) SongNames.recordings(editions, name, artist, album).takeIf { it.isNotEmpty() }?.let { result[name.title] = it }
        }
        for (name in missing()) {
            val found = search(name, artist, album) ?: return result.takeIf { PopularSongs.isEnough(result.size, names.size) }
            found.firstOrNull()?.let { result[name.title] = setOf(it.recording.lowercase()) }
        }
        return result.takeIf { isAnswered || isEnough() }
    }

    /**
     * ListenBrainz knows a song by one title only. MusicBrainz also has those printed on other editions, for example
     * in another language. One question brings the whole album, and what else the artist released under the same titles.
     */
    private suspend fun editions(album: String, artist: String, names: List<SongName>): List<SongNames.Candidate>? {
        fun quoted(name: String) = "\"" + name.replace("\\", "\\\\").replace("\"", "\\\"") + "\""
        val wanted = listOf("release:${quoted(album)}") + names.map { "recording:${quoted(it.title)}" }
        val query = "artist:${quoted(artist)} AND (${wanted.joinToString(" OR ")})"
        return ask(HttpQuestion("$EDITIONS?query=${SubsonicClient.encode(query)}&limit=100&fmt=json", headers = agent), EDITIONS, Editions.serializer())?.candidates
    }

    /** One question for the whole album, with every likely spelling. Finds only names written the same way. */
    private suspend fun lookUp(names: List<SongName>, artist: String, album: String): Map<String, String>? {
        val rows = names.flatMap { name -> SongNames.spellings(name, artist).map { name.title to it } }
        val result = mutableMapOf<String, String>()
        for (batch in rows.chunked(BATCH)) {
            val question = batch.map { (_, spelling) -> Name(spelling.artist, spelling.title, album) }
            val answers = ask(NAMES, ListSerializer(Name.serializer()), question, ListSerializer(Match.serializer())) ?: return null
            for (match in answers.sortedBy { it.index }) {
                val title = batch.getOrNull(match.index)?.first ?: continue
                if (title !in result) result[title] = match.recording.lowercase()
            }
        }
        return result
    }

    /** Finds one song that is written differently. Empty when there is none, null without an answer. */
    private suspend fun search(name: SongName, artist: String, album: String): List<SongNames.Candidate>? {
        SongNames.searches(name, artist, album).forEachIndexed { index, query ->
            val answers = ask(SEARCH, ListSerializer(Search.serializer()), listOf(Search(query)), ListSerializer(Found.serializer()), isExtra = index > 0)
                // It answered a moment ago, so this one was only too hard.
                ?: return if (index > 0) emptyList() else null
            SongNames.best(answers.map { SongNames.Candidate(it.recording, it.title, it.artist, it.album) }, name, artist, album)?.let { return listOf(it) }
        }
        return emptyList()
    }

    // Asking

    private val agent = mapOf("User-Agent" to userAgent)

    /** An [isExtra] question gets one chance, and trouble with it says nothing about the others. */
    private suspend fun <Asked, Told> ask(
        address: String, asks: SerializationStrategy<Asked>, question: Asked, tells: DeserializationStrategy<Told>, isExtra: Boolean = false,
    ): Told? = ask(HttpQuestion(address, reader.encodeToString(asks, question), agent), address, tells, isExtra)

    private suspend fun <Told> ask(question: HttpQuestion, address: String, tells: DeserializationStrategy<Told>, isExtra: Boolean = false): Told? {
        for (attempt in 1..ATTEMPTS_WHEN_INVITED) {
            if (!waitForTurn(address)) return null
            val answer = try {
                transport.ask(question)
            } catch (_: SubsonicError) {
                return null
            }
            when (answer.status) {
                200 -> return try {
                    reader.decodeFromString(tells, answer.body.decodeToString())
                } catch (_: IllegalArgumentException) {
                    null
                }
                429 -> {
                    val reset = answer.headers["x-ratelimit-reset-in"]?.toDoubleOrNull() ?: 60.0
                    return pause(address, reset.coerceAtLeast(1.0).seconds)
                }
                in 500..599 -> {
                    if (isExtra) return null
                    // One busy moment should not cost an album its stars.
                    val invitation = answer.headers["retry-after"]?.toDoubleOrNull()?.seconds
                    if (invitation != null && invitation > LONGEST_INVITATION) return pause(address, invitation)
                    if (attempt >= if (invitation == null) ATTEMPTS else ATTEMPTS_WHEN_INVITED) return pause(address, TROUBLE)
                    delay(invitation ?: (pace * 2 * attempt))
                }
                else -> return pause(address, REFUSAL)
            }
        }
        return null
    }

    /** False when ListenBrainz asked for a pause. A caller who has left does not ask at all. */
    private suspend fun waitForTurn(address: String): Boolean {
        while (true) {
            coroutineContext.ensureActive()
            if (pausedUntil[address]?.hasPassedNow() == false) return false
            val wait = lastCall?.let { pace - it.elapsedNow() } ?: Duration.ZERO
            if (wait <= Duration.ZERO) {
                lastCall = TimeSource.Monotonic.markNow()
                return true
            }
            delay(wait)
        }
    }

    private fun pause(address: String, time: Duration): Nothing? {
        pausedUntil[address] = TimeSource.Monotonic.markNow() + minOf(time, REFUSAL)
        return null
    }

    @Serializable
    private class Question(@SerialName("recording_mbids") val recordings: List<String>)

    @Serializable
    private class Answer(@SerialName("recording_mbid") val recording: String, @SerialName("total_listen_count") val listens: Int? = null)

    @Serializable
    private class Name(@SerialName("artist_credit_name") val artist: String, @SerialName("recording_name") val title: String, @SerialName("release_name") val album: String)

    /** [index] says which of the names it answers. */
    @Serializable
    private class Match(val index: Int, @SerialName("recording_mbid") val recording: String)

    @Serializable
    private class Search(val query: String)

    @Serializable
    private class Found(
        @SerialName("recording_mbid") val recording: String, @SerialName("recording_name") val title: String,
        @SerialName("artist_credit_name") val artist: String, @SerialName("release_name") val album: String? = null,
    )

    /** The songs of an album, each with the releases it is on. */
    @Serializable
    private class Editions(val recordings: List<Recording>) {
        @Serializable
        class Recording(val id: String, @SerialName("artist-credit") val credits: List<Credit>, val releases: List<Release>? = null)

        @Serializable
        class Credit(val name: String)

        @Serializable
        class Release(val title: String, val media: List<Medium>? = null)

        @Serializable
        class Medium(val track: List<Track>? = null)

        @Serializable
        class Track(val title: String)

        val candidates: List<SongNames.Candidate>
            get() = recordings.flatMap { recording ->
                val artist = recording.credits.joinToString(" ") { it.name }
                recording.releases.orEmpty().flatMap { release ->
                    release.media.orEmpty().flatMap { it.track.orEmpty() }.map { SongNames.Candidate(recording.id, it.title, artist, release.title) }
                }
            }
    }

    private companion object {
        const val POPULARITY = "https://api.listenbrainz.org/1/popularity/recording"
        const val NAMES = "https://labs.api.listenbrainz.org/acrr-lookup/json"
        const val SEARCH = "https://labs.api.listenbrainz.org/recording-search/json"
        const val EDITIONS = "https://musicbrainz.org/ws/2/recording"
        const val BATCH = 200
        val REFUSAL = 1.hours
        /** After trouble on their side, which is usually over soon. */
        val TROUBLE = 5.minutes
        const val ATTEMPTS = 3
        /** MusicBrainz turns away every other question when it is busy, and says to come back in a second. */
        const val ATTEMPTS_WHEN_INVITED = 10
        val LONGEST_INVITATION = 5.seconds
        /** Songs of one album to search for one by one. With more unknown than this the album is not on ListenBrainz. */
        const val SEARCH_LIMIT = 30
        /** Their identifiers are always in quotes, so nothing has to be guessed. */
        val reader = Json { ignoreUnknownKeys = true }
    }
}
