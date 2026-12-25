package app.backwater.core

import kotlin.random.Random
import kotlinx.serialization.Serializable

enum class RepeatMode {
    Off, All, One;

    val next: RepeatMode get() = entries[(ordinal + 1) % entries.size]
}

@Serializable
data class QueueItem(val song: Song, val id: String = newId()) {
    companion object {
        fun newId(): String = Random.nextLong().toULong().toString(36)
    }
}

/** What plays, in order. Every change gives a new queue, so a screen can never see one that is half changed. */
@Serializable
data class PlayQueue(
    val items: List<QueueItem> = emptyList(),
    val currentIndex: Int? = null,
    val isShuffled: Boolean = false,
    val repeatMode: RepeatMode = RepeatMode.Off,
    private val originalOrder: List<String> = emptyList(),
) {
    val current: QueueItem? get() = currentIndex?.let(items::getOrNull)
    val isEmpty: Boolean get() = items.isEmpty()
    val upNext: List<QueueItem> get() = currentIndex?.let { items.drop(it + 1) }.orEmpty()
    val history: List<QueueItem> get() = currentIndex?.let { items.take(it) }.orEmpty()

    /** True when the song before or after belongs to the same album, so an album is playing in its own order. */
    val isPlayingAlbum: Boolean
        get() {
            val index = currentIndex ?: return false
            val album = items.getOrNull(index)?.song?.albumId
            return !isShuffled && album != null && listOf(index - 1, index + 1).any { items.getOrNull(it)?.song?.albumId == album }
        }

    val nextAutomatic: QueueItem?
        get() = currentIndex?.let { index ->
            when (repeatMode) {
                RepeatMode.One -> items[index]
                RepeatMode.All -> items[(index + 1) % items.size]
                RepeatMode.Off -> items.getOrNull(index + 1)
            }
        }

    /** What plays next by itself. When one song repeats, that is the song itself. */
    fun upcoming(count: Int): List<QueueItem> = when (repeatMode) {
        RepeatMode.One -> listOfNotNull(current)
        RepeatMode.All -> (upNext + history).take(count)
        RepeatMode.Off -> upNext.take(count)
    }

    /** Without a place to start, shuffled songs begin with any of them and others with the first. */
    fun replacedWith(songs: List<Song>, startAt: Int? = null, shuffled: Boolean = false, random: Random = Random): PlayQueue {
        val items = songs.map { QueueItem(it) }
        val first = startAt ?: if (shuffled && items.isNotEmpty()) items.indices.random(random) else 0
        val queue = PlayQueue(items, if (items.isEmpty()) null else first.coerceIn(0, items.size - 1), false, repeatMode, items.map { it.id })
        return if (shuffled) queue.shuffled(true, random) else queue
    }

    /** The queue after the current song. Null when there is nothing to go on with. */
    fun advanced(automatic: Boolean = false): PlayQueue? {
        val index = currentIndex ?: return null
        return when {
            automatic && repeatMode == RepeatMode.One -> this
            index + 1 < items.size -> copy(currentIndex = index + 1)
            repeatMode == RepeatMode.All || (!automatic && repeatMode == RepeatMode.One) -> copy(currentIndex = 0)
            else -> null
        }
    }

    fun back(): PlayQueue {
        val index = currentIndex ?: return this
        return when {
            index > 0 -> copy(currentIndex = index - 1)
            repeatMode == RepeatMode.All -> copy(currentIndex = items.size - 1)
            else -> this
        }
    }

    fun jumpedTo(id: String): PlayQueue = items.indexOfFirst { it.id == id }.let { if (it < 0) this else copy(currentIndex = it) }

    fun playingNext(songs: List<Song>): PlayQueue {
        val new = songs.map { QueueItem(it) }
        val index = currentIndex
            ?: return copy(items = new, originalOrder = new.map { it.id }, currentIndex = if (new.isEmpty()) null else 0)
        val anchor = originalOrder.indexOf(items[index].id).let { if (it < 0) originalOrder.size else it + 1 }
        return copy(
            items = items.take(index + 1) + new + items.drop(index + 1),
            originalOrder = originalOrder.take(anchor) + new.map { it.id } + originalOrder.drop(anchor),
        )
    }

    fun playingLast(songs: List<Song>): PlayQueue {
        val all = songs.map { QueueItem(it) }
        return copy(
            items = items + all, originalOrder = originalOrder + all.map { it.id },
            currentIndex = currentIndex ?: if (items.isEmpty() && all.isEmpty()) null else 0,
        )
    }

    /** When the current song goes too, the one after it takes its place. */
    fun without(ids: Set<String>): PlayQueue {
        val before = history.count { it.id !in ids }
        val left = items.filter { it.id !in ids }
        return copy(
            items = left, originalOrder = originalOrder.filter { it !in ids },
            currentIndex = if (currentIndex == null || left.isEmpty()) null else before.coerceAtMost(left.size - 1),
        )
    }

    fun withoutUpNext(): PlayQueue = without(upNext.map { it.id }.toSet())

    /** Moves one of the songs that play next. Positions count from the first of them. */
    fun movedUpNext(from: Int, to: Int): PlayQueue {
        val index = currentIndex ?: return this
        val tail = upNext.toMutableList()
        if (from !in tail.indices) return this
        val item = tail.removeAt(from)
        tail.add(to.coerceIn(0, tail.size), item)
        return withTail(index, tail)
    }

    /** Brings upcoming songs to the front of what plays next, or behind everything else. They keep their order. */
    fun movedUpNext(ids: Set<String>, toEnd: Boolean): PlayQueue {
        val index = currentIndex ?: return this
        val (moved, rest) = upNext.partition { it.id in ids }
        return withTail(index, if (toEnd) rest + moved else moved + rest)
    }

    private fun withTail(index: Int, tail: List<QueueItem>): PlayQueue {
        val all = items.take(index + 1) + tail
        return copy(items = all, originalOrder = if (isShuffled) originalOrder else all.map { it.id })
    }

    fun shuffled(shuffled: Boolean, random: Random = Random): PlayQueue {
        if (shuffled == isShuffled) return this
        val playing = current ?: return copy(isShuffled = shuffled)
        if (shuffled) {
            return copy(items = listOf(playing) + items.filter { it.id != playing.id }.shuffled(random), currentIndex = 0, isShuffled = true)
        }
        val byId = items.associateBy { it.id }
        val ordered = originalOrder.mapNotNull(byId::get)
        return copy(items = ordered, currentIndex = ordered.indexOfFirst { it.id == playing.id }, isShuffled = false)
    }

    fun repeating(mode: RepeatMode): PlayQueue = copy(repeatMode = mode)
}
