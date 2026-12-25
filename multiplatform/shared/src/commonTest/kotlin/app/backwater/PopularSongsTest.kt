package app.backwater

import app.backwater.core.Album
import app.backwater.core.BackwaterJson
import app.backwater.core.HttpAnswer
import app.backwater.core.HttpQuestion
import app.backwater.core.HttpTransport
import app.backwater.core.ListenBrainz
import app.backwater.core.ListenCounts
import app.backwater.core.PopularSongs
import app.backwater.core.PopularSongs.Comparison
import app.backwater.core.Song
import app.backwater.core.SongName
import app.backwater.core.SongNames
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.time.Clock
import kotlin.time.Duration
import kotlin.time.Duration.Companion.days
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.TimeMark
import kotlin.time.TimeSource
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

private fun recording(number: Int): String = "00000000-0000-4000-8000-" + number.toString().padStart(12, '0')

private fun album(count: Int, identified: Int = count): List<Song> = (1..count).map { Song("s$it", "Song $it", musicBrainzId = if (it <= identified) recording(it) else "") }

private fun names(titles: List<String>): List<SongName> = titles.map { SongName(it, "Artist") }

private fun named(titles: List<String>) = Comparison.Names(names(titles), "Artist", "Album")

class PopularSongsTest {
    private fun stars(vararg listens: Int): Set<String> =
        PopularSongs.pick(album(listens.size), Comparison.Recordings(emptyList()), listens.withIndex().associate { recording(it.index + 1) to it.value })

    @Test fun marksWhatStandsOut() = assertEquals(setOf("s2", "s4"), stars(240_000, 2_200_000, 750_000, 1_450_000, 600_000, 420_000, 350_000, 130_000))

    @Test fun marksThreeAtMost() = assertEquals(setOf("s1", "s2", "s3"), stars(900, 800, 700, 600, 100, 100, 100, 100, 100))

    @Test fun marksTheFirstWhenNothingStandsOut() {
        assertEquals(setOf("s3"), stars(1000, 1050, 1300, 1100, 990))
        assertEquals(setOf("s1"), stars(90, 3, 2, 1, 0))
        assertEquals(setOf("s1"), stars(10, 3, 2, 1, 0))
    }

    @Test fun marksWhatIsCloseToTheFirst() {
        assertEquals(setOf("s2", "s3"), stars(1000, 1080, 1200, 1050, 990))
        assertEquals(setOf("s3", "s4", "s5"), stars(1000, 1001, 1002, 1003, 1004))
    }

    @Test fun leavesTheFirstAloneWhenSomethingStandsOut() = assertEquals(setOf("s1"), stars(150, 145, 100, 90, 80))

    @Test fun marksNothingWhenAlmostNobodyListens() {
        assertEquals(emptySet(), stars(9, 3, 2, 1, 0))
        assertEquals(emptySet(), stars(0, 0, 0, 0, 0))
        assertEquals(emptySet(), PopularSongs.pick(album(5), Comparison.Recordings(emptyList()), emptyMap()))
    }

    @Test fun marksSongsOnSinglesAndShortRecords() {
        assertEquals(setOf("s1"), stars(40))
        assertEquals(emptySet(), stars(9))
        assertEquals(setOf("s1"), stars(5000, 1000))
        assertEquals(setOf("s1", "s2"), stars(1000, 990))
        assertEquals(setOf("s2"), stars(200, 5000, 300))
    }

    @Test fun comparesByTagsAndOtherwiseByName() {
        val named = Album("a", "Album", artist = "Artist")
        assertEquals(Comparison.Recordings((1..8).map(::recording)), PopularSongs.comparison(album(10, 8), named))
        assertEquals(named((1..10).map { "Song $it" }.sorted()), PopularSongs.comparison(album(10, 7), named))
        assertNull(PopularSongs.comparison(album(10, 7), Album("a", "Album")))
        assertNull(PopularSongs.comparison(album(10, 7), Album("a", "", artist = "Artist")))
        // Singles and short records too, but not by one title that every song has.
        assertEquals(Comparison.Recordings((1..3).map(::recording)), PopularSongs.comparison(album(3), named))
        assertEquals(Comparison.Recordings(listOf(recording(1))), PopularSongs.comparison(album(1), named))
        assertEquals(named(listOf("Song 1", "Song 2")), PopularSongs.comparison(album(2, 0), named))
        assertNull(PopularSongs.comparison((1..3).map { Song("s$it", "Untitled") }, named))
        assertNull(PopularSongs.comparison(emptyList(), named))
    }

    @Test fun marksOneOfTwoSongsWithTheSameName() {
        val songs = listOf("Interlude", "Low Tide", "Interlude", "Salt", "Rope", "Lamp").mapIndexed { index, title -> Song("s${index + 1}", title) }
        val listens = mapOf("Interlude" to 5000, "Low Tide" to 100, "Salt" to 90, "Rope" to 80, "Lamp" to 70)
        assertEquals(setOf("s1"), PopularSongs.pick(songs, named(emptyList()), listens))
    }

    @Test fun acceptsOnlyASingleIdentifier() {
        fun of(id: String?) = PopularSongs.recording(Song("1", musicBrainzId = id))
        assertEquals("abcdef00-0000-4000-8000-000000000001", of("ABCDEF00-0000-4000-8000-000000000001"))
        assertNull(of("${recording(1)}/${recording(1)}"))
        assertNull(of(""))
        assertNull(of(null))
    }

    @Test fun readsTheIdentifierNavidromeSends() {
        val json = """{"id":"1","title":"Low Tide","musicBrainzId":"${recording(1)}"}"""
        assertEquals(recording(1), BackwaterJson.decodeFromString(Song.serializer(), json).musicBrainzId)
        assertNull(BackwaterJson.decodeFromString(Song.serializer(), """{"id":"1","title":"Low Tide"}""").musicBrainzId)
    }

    @Test fun countsAreGoodForAMonth() {
        assertTrue(ListenCounts.nothing().isFresh())
        assertTrue(!ListenCounts.nothing().isRecognized)
        assertTrue(ListenCounts.now(mapOf("Low Tide" to 0)).isFresh())
        assertTrue(!ListenCounts(mapOf("Low Tide" to 3), Clock.System.now() - 31.days).isFresh())
        val stored = BackwaterJson.encodeToString(ListenCounts.serializer(), ListenCounts.now(mapOf("Low Tide" to 3)))
        assertTrue(BackwaterJson.decodeFromString(ListenCounts.serializer(), stored).isFresh())
    }
}

/** Answers like ListenBrainz and remembers what it was asked. */
private class ListenTransport : HttpTransport {
    class Asked(val question: HttpQuestion, val recordings: List<String>, val time: TimeMark)

    var status = 200
    /** The status of the address that looks up names, when it differs. */
    var namesStatus: Int? = null
    var headers = emptyMap<String, String>()
    /** Names that ListenBrainz does not know. */
    var unknown = emptySet<String>()
    /** What a search brings, by what was searched for. */
    var results = emptyMap<String, List<String>>()
    var searchStatus: Int? = null
    var tooHard = emptySet<String>()
    /** How many times it is busy before it answers. */
    var busy = 0
    /** The titles that MusicBrainz has for the recordings of the album, by number of the recording. */
    var printed = emptyList<Triple<Int, List<String>, String>>()
    var printedStatus = 200
    /** How many times MusicBrainz says to come back, and after how long. */
    var printedBusy = 0
    var comeBackAfter = "0"

    val asked = mutableListOf<Asked>()
    val askedNames = mutableListOf<List<Map<String, String>>>()
    val searched = mutableListOf<String>()
    val editions = mutableListOf<HttpQuestion>()

    override suspend fun get(url: String, timeoutSeconds: Int) = error("Only questions")

    private fun answer(body: String, status: Int, headers: Map<String, String> = this.headers) = HttpAnswer(status, body.encodeToByteArray(), "application/json", headers)

    private fun rows(question: HttpQuestion): List<Map<String, String>> =
        (Json.parseToJsonElement(question.json!!) as JsonArray).map { row -> row.jsonObject.mapValues { it.value.jsonPrimitive.content } }

    override suspend fun ask(question: HttpQuestion): HttpAnswer = when {
        "recording-search" in question.url -> {
            val query = rows(question).first().getValue("query")
            searched += query
            answer("[${results[query].orEmpty().joinToString(",")}]", if (query in tooHard) 503 else searchStatus ?: status)
        }
        // "Song 7" is recording 7. The answers come in no useful order, like the real ones.
        "labs.api" in question.url -> {
            val rows = rows(question).also { askedNames += it }
            val found = rows.withIndex().reversed().mapNotNull { (index, row) ->
                val title = row.getValue("recording_name")
                title.substringAfterLast(' ').toIntOrNull()?.takeIf { title !in unknown }?.let { """{"index":$index,"recording_arg":"$title","recording_mbid":"${recording(it).uppercase()}","release_name":"Album"}""" }
            }
            answer("[${found.joinToString(",")}]", namesStatus ?: status)
        }
        "musicbrainz.org" in question.url -> {
            editions += question
            if (printedBusy-- > 0) {
                answer("", 503, mapOf("retry-after" to comeBackAfter))
            } else {
                val recordings = printed.map { (number, titles, album) ->
                    val releases = titles.joinToString(",") { """{"title":"$album","media":[{"track":[{"title":"$it"}]}]}""" }
                    """{"id":"${recording(number)}","title":"Song","artist-credit":[{"name":"Artist"}],"releases":[$releases]}"""
                }
                answer("""{"count":${recordings.size},"recordings":[${recordings.joinToString(",")}]}""", printedStatus, emptyMap())
            }
        }
        else -> {
            val recordings = Json.parseToJsonElement(question.json!!).jsonObject.getValue("recording_mbids").jsonArray.map { it.jsonPrimitive.content }
            asked += Asked(question, recordings, TimeSource.Monotonic.markNow())
            if (busy-- > 0) answer("", 503, emptyMap())
            else answer(recordings.joinToString(",", "[", "]") { id ->
                val number = id.takeLast(12).toInt()
                """{"recording_mbid":"$id","total_listen_count":${if (number == 1) "null" else "${number * 10}"},"total_user_count":1}"""
            }, status)
        }
    }
}

class ListenBrainzTest {
    private val transport = ListenTransport()
    private val service = service()

    private fun service(pace: Duration = Duration.ZERO) = ListenBrainz("Backwater/1 ( https://example.org )", transport, pace)

    private fun of(vararg numbers: Int) = Comparison.Recordings(numbers.map(::recording))

    private fun found(number: Int, title: String, artist: String = "Artist", album: String = "Album") =
        """{"recording_mbid":"${recording(number)}","recording_name":"$title","artist_credit_name":"$artist","release_name":"$album"}"""

    private val fiveSongs = (2..6).map { "Song $it" }
    private val others = listOf("Ebbe", "Salz", "Seil I", "Seil II")

    @Test fun sendsTheRecordingsAndNothingElse() = runTest {
        assertEquals(mapOf(recording(1) to 0, recording(2) to 20), service.listens(of(1, 2)))
        val question = transport.asked.single().question
        assertEquals("https://api.listenbrainz.org/1/popularity/recording", question.url)
        assertEquals(mapOf("User-Agent" to "Backwater/1 ( https://example.org )"), question.headers)
        assertEquals("""{"recording_mbids":["${recording(1)}","${recording(2)}"]}""", question.json)
    }

    @Test fun findsSongsWithoutTagsByName() = runTest {
        val titles = listOf("Song 2", "Song 3", "Song 4", "Song 5", "Lost")
        assertEquals(mapOf("Song 2" to 20, "Song 3" to 30, "Song 4" to 40, "Song 5" to 50, "Lost" to 0), service.listens(named(titles)))
        assertEquals(listOf(titles.map { mapOf("artist_credit_name" to "Artist", "recording_name" to it, "release_name" to "Album") }), transport.askedNames.toList())
        assertEquals(listOf((2..5).map(::recording)), transport.asked.map { it.recordings })
    }

    @Test fun comparesNothingWhenTooManyNamesAreUnknown() = runTest {
        transport.unknown = setOf("Song 2", "Song 3", "Song 4")
        assertEquals((fiveSongs + ListenCounts.UNRECOGNIZED).associateWith { 0 }, service.listens(named(fiveSongs)))
        assertTrue(transport.asked.isEmpty())
    }

    @Test fun keepsAskingForTagsWhenNamesAreRefused() = runTest {
        transport.namesStatus = 403
        assertNull(service.listens(named(fiveSongs)))
        assertNull(service.listens(named(fiveSongs)))
        assertEquals(1, transport.askedNames.size)
        assertEquals(mapOf(recording(2) to 20), service.listens(of(2)))
    }

    @Test fun searchesForSongsThatAreWrittenDifferently() = runTest {
        transport.unknown = setOf("Song 6")
        transport.results = mapOf(
            "Artist Song 6" to listOf(found(8, "Song 6", artist = "Someone Else")),
            "Artist Song 6 Album" to listOf(found(8, "Song 6", artist = "Someone Else"), found(9, "Song 6", album = "A Night on Stage"), found(7, "The Song 6")),
        )
        assertEquals(mapOf("Song 2" to 20, "Song 3" to 30, "Song 4" to 40, "Song 5" to 50, "Song 6" to 70), service.listens(named(fiveSongs)))
        assertEquals(listOf("Artist Song 6", "Artist Song 6 Album"), transport.searched.toList())
    }

    @Test fun goesOnWhenALongerSearchIsTooHard() = runTest {
        transport.unknown = setOf("Song 5", "Song 6")
        transport.results = mapOf("Artist Song 6" to listOf(found(7, "Song 6")))
        transport.tooHard = setOf("Artist Song 5 Album")
        assertEquals(mapOf("Song 2" to 20, "Song 3" to 30, "Song 4" to 40, "Song 5" to 0, "Song 6" to 70), service.listens(named(fiveSongs)))
        assertEquals(listOf("Artist Song 5", "Artist Song 5 Album", "Artist Song 6"), transport.searched.toList())
    }

    @Test fun doesWithoutTheSearchWhenEnoughIsKnown() = runTest {
        transport.unknown = setOf("Song 6")
        transport.searchStatus = 403
        assertEquals(50, service.listens(named(fiveSongs))?.get("Song 5"))
        // With less than that there is no answer yet, so the album is asked for again another time.
        transport.unknown = setOf("Song 5", "Song 6")
        assertNull(service.listens(named(fiveSongs)))
        assertEquals(1, transport.searched.size)
    }

    @Test fun findsTheTitlesOfAnotherEdition() = runTest {
        transport.unknown = others.toSet()
        transport.printed = listOf(
            Triple(2, listOf("Low Tide", "Ebbe"), "Album"), Triple(3, listOf("Salt", "Salz"), "Album"), Triple(4, listOf("Rope I", "Seil I"), "Album"),
            Triple(5, listOf("Rope II", "Seil II"), "Album"), Triple(8, listOf("Ebbe"), "A Night on Stage"),
        )
        // "Ebbe" is on two albums, and is played as often as both together.
        assertEquals(mapOf("Ebbe" to 100, "Salz" to 30, "Seil I" to 40, "Seil II" to 50), service.listens(named(others)))
        assertTrue(transport.searched.isEmpty())
        val question = transport.editions.single()
        assertNull(question.json)
        assertEquals(setOf("User-Agent"), question.headers.keys)
        assertEquals("https://musicbrainz.org/ws/2/recording", question.url.substringBefore('?'))
        val query = """artist:"Artist" AND (release:"Album" OR recording:"Ebbe" OR recording:"Salz" OR recording:"Seil I" OR recording:"Seil II")"""
        val written = query.map { if (it in "\":() ") "%" + it.code.toString(16).uppercase().padStart(2, '0') else "$it" }.joinToString("")
        assertEquals("query=$written&limit=100&fmt=json", question.url.substringAfter('?'))
    }

    @Test fun comesBackWhenItIsTold() = runTest {
        transport.unknown = others.toSet()
        transport.printed = others.mapIndexed { index, title -> Triple(index + 2, listOf(title), "Album") }
        transport.printedBusy = 7
        assertEquals(50, service.listens(named(others))?.get("Seil II"))
        assertEquals(8, transport.editions.size)
        // Not at once when that is a long time.
        transport.printedBusy = 1
        transport.comeBackAfter = "600"
        assertNull(service.listens(named(others)))
        assertNull(service.listens(named(others)))
        assertEquals(9, transport.editions.size)
    }

    @Test fun asksForOtherEditionsOnlyWhenTooFewAreKnown() = runTest {
        transport.unknown = setOf("Song 5", "Song 6")
        assertEquals(40, service.listens(named(fiveSongs))?.get("Song 4"))
        assertTrue(transport.editions.isEmpty())
        // Without an answer nothing is known about the album, so it is asked for again another time.
        transport.unknown = setOf("Song 4", "Song 5", "Song 6")
        transport.printedStatus = 403
        assertNull(service.listens(named(fiveSongs)))
        assertEquals(1, transport.editions.size)
        assertEquals(mapOf(recording(2) to 20), service.listens(of(2)))
        // The search may still find them.
        transport.results = mapOf("Artist Song 6" to listOf(found(7, "Song 6")))
        assertEquals(70, service.listens(named(fiveSongs))?.get("Song 6"))
    }

    @Test fun doesNotSearchForAWholeUnknownCollection() = runTest {
        val titles = (1..40).map { "Song $it" }
        transport.unknown = titles.toSet()
        assertTrue(assertNotNull(service.listens(named(titles))).values.all { it == 0 })
        assertTrue(transport.searched.isEmpty())
    }

    @Test fun dividesLongAlbumsAndKeepsItsPace() = runTest {
        assertEquals(450, service(300.milliseconds).listens(Comparison.Recordings((1..450).map(::recording)))?.size)
        assertEquals(listOf(200, 200, 50), transport.asked.map { it.recordings.size })
        assertTrue(transport.asked.zipWithNext().all { (one, next) -> one.time.elapsedNow() - next.time.elapsedNow() >= 280.milliseconds })
    }

    @Test fun staysQuietAfterARefusal() = runTest {
        for ((count, status) in listOf(401, 403, 429).withIndex()) {
            val service = service()
            transport.status = status
            assertNull(service.listens(of(2)))
            transport.status = 200
            assertNull(service.listens(of(2)))
            assertEquals(count + 1, transport.asked.size)
        }
    }

    @Test fun triesAgainWhenItIsBusy() = runTest {
        transport.busy = 2
        assertEquals(mapOf(recording(2) to 20), service.listens(of(2)))
        assertEquals(3, transport.asked.size)
        // Not forever.
        transport.busy = 9
        assertNull(service.listens(of(2)))
        assertEquals(6, transport.asked.size)
        assertNull(service.listens(of(2)))
        assertEquals(6, transport.asked.size)
    }

    @Test fun waitsAsLongAsItIsTold() = runTest {
        transport.status = 429
        transport.headers = mapOf("x-ratelimit-reset-in" to "1")
        assertNull(service.listens(of(2)))
        transport.status = 200
        withContext(Dispatchers.Default) { delay(1100) }
        assertEquals(mapOf(recording(2) to 20), service.listens(of(2)))
    }

    @Test fun doesNotAskForAnAlbumThatWasLeft() = runTest {
        val service = service(500.milliseconds)
        service.listens(of(2))
        withContext(Dispatchers.Default) {
            val left = async { service.listens(of(3)) }
            delay(50)
            left.cancelAndJoin()
            delay(600)
        }
        assertEquals(1, transport.asked.size)
    }
}

class SongNamesTest {
    @Test fun findsTheGuest() {
        assertEquals("Low Tide" to "Ines Morrow", SongNames.withoutGuest("Low Tide (feat. Ines Morrow)"))
        assertEquals("Low Tide" to "Ines Morrow", SongNames.withoutGuest("Low Tide [Ft Ines Morrow]"))
        assertEquals("Low Tide" to "Ines Morrow", SongNames.withoutGuest("Low Tide Featuring Ines Morrow"))
        assertEquals("Lift the Left Oar" to null, SongNames.withoutGuest("Lift the Left Oar"))
    }

    @Test fun keepsSearchesShort() {
        val song = SongName("Low Tide (feat. Ines)", "Artist")
        assertEquals(listOf("Artist Low Tide", "Artist Low Tide Album"), SongNames.searches(song, "Artist", "Album"))
        assertEquals(listOf("Artist Low Tide"), SongNames.searches(song, "Artist", "All the Names We Gave to the Sea"))
        assertEquals(emptyList(), SongNames.searches(SongName("+", "Artist"), "Artist", "Album"))
    }

    @Test fun dropsRemarks() {
        assertEquals("Low Tide", SongNames.withoutRemarks("Low Tide (Album Version (Explicit))"))
        assertEquals("[hidden track]", SongNames.withoutRemarks("[hidden track]"))
    }

    @Test fun triesTheNameFromTheLibraryFirst() {
        assertEquals(listOf(SongNames.Spelling("Artist", "Low Tide")), SongNames.spellings(SongName("Low Tide", "Artist"), "Artist"))
        val guests = SongNames.spellings(SongName("Low Tide (feat. Ines and Marea)", "The Artist, Ines"), "Artist")
        assertEquals(SongNames.Spelling("Artist", "Low Tide (feat. Ines and Marea)"), guests.first())
        for (artist in listOf("Artist feat. Ines & Marea", "The Artist feat. Ines", "The Artist")) assertTrue(SongNames.Spelling(artist, "Low Tide") in guests, artist)
        assertEquals(guests.toSet().size, guests.size)
    }

    @Test fun tellsSongsApart() {
        val pairs = listOf(
            Triple("Feedbacker, Pt. 1", "feedbacker, Part 1", true), Triple("Feedbacker, Pt. 1", "feedbacker, Part 2", false),
            Triple("Decline I", "Decline II", false), Triple("Übermensch", "Ubermensch", true), Triple("Don't Look", "Don’t look", true),
            Triple("Low Tide (Album Version)", "Low Tide", true), Triple("Low Tide", "Low Tide (feat. Ines)", true), Triple("Low Tide", "High Water", false),
        )
        for ((title, other, isSame) in pairs) {
            val best = SongNames.best(listOf(SongNames.Candidate("x", other, "Artist feat. Ines", "Album")), SongName(title, "Artist"), "Artist", "Album")
            assertEquals(isSame, best != null, "$title, $other")
        }
    }
}
