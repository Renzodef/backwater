package app.backwater

import app.backwater.audio.PlaybackProblem
import app.backwater.audio.SilentEngine
import app.backwater.audio.Track
import app.backwater.core.LyricLine
import app.backwater.core.Lyrics
import app.backwater.core.PlayQueue
import app.backwater.core.QueueItem
import app.backwater.core.RepeatMode
import app.backwater.core.Song
import app.backwater.player.LyricsState
import app.backwater.player.Player
import app.backwater.player.PlayerHost
import app.backwater.player.PlayerNotice
import app.backwater.player.PlayerSnapshot
import app.backwater.player.SleepTimer
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.time.Clock
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.minutes
import kotlin.time.Duration.Companion.seconds
import kotlin.time.Instant
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.testTimeSource

@OptIn(ExperimentalCoroutinesApi::class)
class PlayerTest {
    private class Host : PlayerHost {
        var isConnected = true
        var onDevice = setOf<String>()
        var hasOtherSource = false
        var words: Lyrics? = null
        var offset = 0.0
        val reports = mutableListOf<Pair<String, Boolean>>()
        var fetches = 0
        var kept: PlayerSnapshot? = null
        override var canReturn = true

        override fun track(item: QueueItem, inAlbum: Boolean): Track? = when {
            item.song.id in onDevice -> Track(item.id, item.song, file = item.song.id)
            isConnected -> Track(item.id, item.song, url = item.song.id)
            else -> null
        }

        override fun findOtherSource(song: Song) = hasOtherSource
        override suspend fun findServer() = isConnected
        override fun lyrics(song: Song) = flowOf(words)
        override fun lyricsOffset(song: Song) = offset
        override fun report(song: Song, isSubmission: Boolean) { reports += song.id to isSubmission }
        override fun fetchAhead(queue: PlayQueue) { fetches++ }
        override fun keep(snapshot: PlayerSnapshot) { kept = snapshot }
        override fun queueChanged() = Unit
    }

    private class Scene(val test: TestScope, scope: CoroutineScope) {
        val host = Host()
        val engine = SilentEngine(scope, test.testTimeSource)
        val player = Player(engine, scope, host, test.testTimeSource, object : Clock {
            override fun now() = Instant.fromEpochMilliseconds(test.currentTime)
        })
        val songs = List(4) { Song("song-$it", "Song $it", duration = 100) }

        fun pass(seconds: Int) {
            test.advanceTimeBy(seconds.seconds)
            test.runCurrent()
        }
    }

    private fun scene(body: Scene.() -> Unit) = runTest { Scene(this, backgroundScope).body() }

    @Test
    fun songsFollowEachOther() = scene {
        player.play(songs)
        assertEquals("song-1", engine.next?.song?.id)
        pass(101)
        assertEquals("song-1", player.currentSong?.id)
        assertEquals("song-2", engine.next?.song?.id, "The one after is handed over in time")
        assertTrue(player.isPlaying)
        pass(300)
        assertFalse(player.isPlaying, "Nothing is left")
        assertEquals("song-3", player.currentSong?.id)
        assertEquals(0.0, player.position)
    }

    @Test
    fun changesOfTheQueueReachTheEngine() = scene {
        player.play(songs)
        player.playNext(listOf(Song("extra", duration = 100)))
        assertEquals("extra", engine.next?.song?.id)
        player.remove(setOf(player.queue.upNext.first().id))
        assertEquals("song-1", engine.next?.song?.id)
        player.setRepeat(RepeatMode.One)
        assertEquals("song-0", engine.next?.song?.id)
        pass(101)
        assertEquals("song-0", player.currentSong?.id)
        assertTrue(player.position < 2, "It starts again")
        player.setRepeat(RepeatMode.Off)
        player.clearUpNext()
        assertNull(engine.next)
        player.remove(setOf(player.queue.current!!.id))
        assertTrue(player.queue.isEmpty)
        assertFalse(player.isPlaying)
    }

    @Test
    fun aPlayCountsAfterHalfTheSong() = scene {
        player.play(songs)
        assertEquals(listOf("song-0" to false), host.reports)
        pass(20)
        player.seek(90.0)
        pass(5)
        assertEquals(1, host.reports.size, "Jumping ahead is not listening")
        player.seek(10.0)
        pass(30)
        assertEquals("song-0" to true, host.reports.last())
        pass(20)
        assertEquals(2, host.reports.size, "Only once")
    }

    @Test
    fun previousFirstGoesBackToTheStart() = scene {
        player.play(songs, startAt = 1)
        pass(10)
        player.previous()
        assertEquals("song-1", player.currentSong?.id)
        assertEquals(0.0, player.position)
        player.previous()
        assertEquals("song-0", player.currentSong?.id)
    }

    @Test
    fun theQueueOfTheLastTimeWaitsForPlay() = scene {
        player.restore(PlayerSnapshot(PlayQueue().replacedWith(songs, startAt = 2), 42.0))
        assertFalse(player.isPlaying)
        assertNull(engine.current)
        player.resume()
        pass(1)
        assertEquals("song-2", engine.current?.song?.id)
        assertEquals(43.0, player.position, 0.3)
    }

    @Test
    fun theMusicGoesOnWhenTheServerIsBack() = scene {
        player.play(songs)
        pass(30)
        host.isConnected = false
        player.onProblem(player.queue.current!!.id, PlaybackProblem.Connection)
        pass(6)
        assertTrue(player.isWaitingForConnection)
        assertEquals(PlayerNotice.NoConnection, player.notice)
        host.isConnected = true
        pass(6)
        assertFalse(player.isWaitingForConnection)
        assertNull(player.notice)
        assertEquals("song-0", player.currentSong?.id)
        assertTrue(player.position in 30.0..36.5, "It goes on from the same place, not ${player.position}")
        pass(25)
        assertEquals(1, host.reports.count { it.second }, "The time before the problem counts too")
    }

    @Test
    fun aSongOnTheDeviceReplacesSilence() = scene {
        player.play(songs)
        host.isConnected = false
        host.onDevice = setOf("song-2")
        player.onProblem(player.queue.current!!.id, PlaybackProblem.Connection)
        pass(15)
        assertEquals("song-0", player.currentSong?.id)
        pass(20)
        assertEquals("song-2", player.currentSong?.id)
        assertTrue(player.isPlaying)
        assertFalse(player.isWaitingForConnection)
    }

    @Test
    fun aBrokenFileGetsOneMoreChance() = scene {
        host.hasOtherSource = true
        player.play(songs)
        val first = player.queue.current!!.id
        player.onProblem(first, PlaybackProblem.Unreadable)
        assertEquals("song-0", player.currentSong?.id)
        player.onProblem(first, PlaybackProblem.Unreadable)
        assertEquals("song-1", player.currentSong?.id)
        assertEquals(PlayerNotice.Failed, player.notice)
        host.hasOtherSource = false
        player.onProblem(player.queue.current!!.id, PlaybackProblem.Unreadable)
        player.onProblem(player.queue.current!!.id, PlaybackProblem.Unreadable)
        assertFalse(player.isPlaying, "After three in a row something else is wrong")
    }

    @Test
    fun theSleepTimerFadesAndStops() = scene {
        player.play(songs)
        player.sleepAfter(1.minutes)
        pass(50)
        assertEquals(1f, engine.fade)
        pass(6)
        assertTrue(engine.fade in 0.3f..0.7f, "${engine.fade}")
        pass(5)
        assertFalse(player.isPlaying)
        assertNull(player.sleepTimer)
        player.resume()
        assertEquals(1f, engine.fade)
        assertTrue(player.isPlaying)
    }

    @Test
    fun theTimerCanWaitForTheEndOfTheSong() = scene {
        player.play(songs)
        player.setTimer(SleepTimer.EndOfSong)
        assertNull(engine.next)
        pass(101)
        assertFalse(player.isPlaying)
        assertEquals("song-1", player.currentSong?.id)
        player.resume()
        pass(5)
        assertEquals("song-1", engine.current?.song?.id)
        assertEquals("song-2", engine.next?.song?.id)
    }

    @Test
    fun linesComeAtTheirMoment() = scene {
        host.words = Lyrics(List(10) { LyricLine(it, it * 10.0, "Line $it") }, isSynced = true)
        player.play(songs)
        pass(9)
        assertIs<LyricsState.Loaded>(player.lyrics)
        assertEquals(0, player.lyricIndex)
        test.advanceTimeBy(900.milliseconds)
        assertEquals(1, player.lyricIndex, "A little early, not at the next look of the clock")
        host.offset = 10.0
        player.updateLyricIndex()
        assertEquals(1, player.lyricIndex.let { it!! - 1 })
        player.seekToLyric(50.0)
        assertEquals(40.0, player.position)
        assertEquals(5, player.lyricIndex)
    }

    @Test
    fun theNextSongsAreFetchedOnlyWhenOneIsHeard() = scene {
        player.play(songs)
        pass(4)
        assertEquals(0, host.fetches)
        pass(20)
        assertTrue(host.fetches in 2..4, "${host.fetches}")
        assertEquals("song-0", host.kept?.queue?.current?.song?.id)
        assertTrue(host.kept!!.position > 10)
    }
}
