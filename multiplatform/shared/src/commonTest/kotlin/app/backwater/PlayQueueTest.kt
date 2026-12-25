package app.backwater

import app.backwater.core.PlayQueue
import app.backwater.core.QueueItem
import app.backwater.core.RepeatMode
import app.backwater.core.Song
import kotlin.random.Random
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

private fun songs(count: Int) = List(count) { Song("s$it", "Song $it") }
private fun List<QueueItem>.ids() = map { it.song.id }

class PlayQueueTest {
    private fun queue(count: Int, startAt: Int = 0) = PlayQueue().replacedWith(songs(count), startAt)

    @Test fun tellsWhatPlaysNextByItself() {
        assertTrue(PlayQueue().upcoming(3).isEmpty())
        val queue = queue(4, 2)
        assertEquals(listOf("s3"), queue.upcoming(3).ids())
        assertEquals(listOf("s3", "s0"), queue.repeating(RepeatMode.All).upcoming(2).ids())
        assertEquals(listOf("s3", "s0", "s1"), queue.repeating(RepeatMode.All).upcoming(9).ids())
        assertEquals(listOf("s2"), queue.repeating(RepeatMode.One).upcoming(3).ids())
    }

    @Test fun startsAtRequestedSongAndAdvances() {
        val queue = queue(3, 1)
        assertEquals("s1", queue.current?.song?.id)
        assertEquals(listOf("s2"), queue.upNext.ids())
        assertEquals(listOf("s0"), queue.history.ids())
        val last = assertNotNull(queue.advanced())
        assertEquals("s2", last.current?.song?.id)
        assertNull(last.advanced())
    }

    @Test fun repeatModesDecideWhatFollowsTheLastSong() {
        val queue = queue(2, 1)
        assertNull(queue.nextAutomatic)
        val all = queue.repeating(RepeatMode.All)
        assertEquals("s0", all.nextAutomatic?.song?.id)
        val one = assertNotNull(all.advanced(automatic = true)).repeating(RepeatMode.One)
        assertEquals("s0", one.nextAutomatic?.song?.id)
        assertEquals("s0", one.advanced(automatic = true)?.current?.song?.id)
        assertEquals("s1", one.advanced()?.current?.song?.id)
        assertEquals("s0", one.advanced()?.advanced()?.current?.song?.id)
    }

    @Test fun goingBackStopsAtFirstUnlessRepeatingAll() {
        assertEquals("s0", queue(3).back().current?.song?.id)
        assertEquals("s2", queue(3).repeating(RepeatMode.All).back().current?.song?.id)
    }

    @Test fun shuffleKeepsCurrentFirstAndUnshuffleRestoresOrder() {
        val shuffled = queue(6, 2).shuffled(true, Random(7))
        assertTrue(shuffled.isShuffled)
        assertEquals("s2", shuffled.current?.song?.id)
        assertEquals(0, shuffled.currentIndex)
        assertEquals(songs(6).map { it.id }.toSet(), shuffled.items.ids().toSet())
        assertNotEquals(songs(6).map { it.id }, shuffled.items.ids())
        val next = assertNotNull(shuffled.advanced())
        val plain = next.shuffled(false)
        assertEquals(songs(6).map { it.id }, plain.items.ids())
        assertEquals(next.current, plain.current)
    }

    @Test fun playNextAndLastKeepPositionsThroughUnshuffle() {
        val queue = queue(3).playingNext(listOf(Song("n1"))).playingLast(listOf(Song("z1")))
        assertEquals(listOf("s0", "n1", "s1", "s2", "z1"), queue.items.ids())
        val shuffled = queue.shuffled(true, Random(3)).playingNext(listOf(Song("n2")))
        assertEquals("n2", shuffled.upNext.first().song.id)
        assertEquals(listOf("s0", "n2", "n1", "s1", "s2", "z1"), shuffled.shuffled(false).items.ids())
    }

    @Test fun addingToAnEmptyQueueStartsIt() {
        assertEquals("s0", PlayQueue().playingNext(songs(2)).current?.song?.id)
        assertEquals(0, PlayQueue().playingLast(songs(1)).currentIndex)
        assertNull(PlayQueue().playingLast(emptyList()).currentIndex)
    }

    @Test fun removingAdjustsCurrentIndex() {
        fun PlayQueue.without(id: String) = without(items.filter { it.song.id == id }.map { it.id }.toSet())
        var queue = queue(4, 2).without("s0")
        assertEquals("s2", queue.current?.song?.id)
        queue = queue.without("s2")
        assertEquals("s3", queue.current?.song?.id)
        queue = queue.without("s3")
        assertEquals("s1", queue.current?.song?.id)
        queue = queue.without("s1")
        assertNull(queue.current)
        assertTrue(queue.isEmpty)
    }

    @Test fun reordersOnlyUpcomingSongs() {
        var queue = queue(5, 1).movedUpNext(2, 0)
        assertEquals(listOf("s0", "s1", "s4", "s2", "s3"), queue.items.ids())
        queue = queue.movedUpNext(0, 2)
        assertEquals(listOf("s0", "s1", "s2", "s3", "s4"), queue.items.ids())
        queue = queue.movedUpNext(setOf(queue.upNext[0].id, queue.upNext[2].id), toEnd = true)
        assertEquals(listOf("s0", "s1", "s3", "s2", "s4"), queue.items.ids())
        assertEquals(listOf("s0", "s1"), queue.withoutUpNext().items.ids())
    }

    @Test fun shuffledSongsStartWithAnyOfThem() {
        val random = Random(7)
        val queues = List(300) { PlayQueue().replacedWith(songs(5), shuffled = true, random = random) }
        assertEquals(5, queues.map { it.current?.song?.id }.toSet().size)
        assertEquals(setOf(0), queues.map { it.currentIndex }.toSet())
        assertEquals(setOf(5), queues.map { it.items.ids().toSet().size }.toSet())
        // A song that was asked for still comes first.
        assertEquals("s3", PlayQueue().replacedWith(songs(5), 3, shuffled = true).current?.song?.id)
        assertEquals("s0", PlayQueue().replacedWith(songs(5)).current?.song?.id)
    }

    @Test fun removedSongsStayAwayWhenShuffleEnds() {
        val shuffled = queue(6).shuffled(true, Random(5))
        val gone = shuffled.upNext.take(2)
        val plain = shuffled.without(gone.map { it.id }.toSet()).shuffled(false)
        assertEquals(songs(6).map { it.id } - gone.ids().toSet(), plain.items.ids())
    }

    @Test fun knowsWhenAnAlbumIsPlaying() {
        val songs = listOf("a", "a", "b", null, null).mapIndexed { index, album -> Song("$index", albumId = album) }
        assertFalse(PlayQueue().isPlayingAlbum)
        assertEquals(listOf(true, true, false, false, false), songs.indices.map { PlayQueue().replacedWith(songs, it).isPlayingAlbum })
    }
}
