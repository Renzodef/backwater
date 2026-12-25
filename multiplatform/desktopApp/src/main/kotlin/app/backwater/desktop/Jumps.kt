package app.backwater.desktop

import androidx.compose.runtime.snapshotFlow
import app.backwater.player.Player
import kotlin.math.abs

/** Systems count the seconds of a song by themselves. This tells when the place in the song is not where they think it is. */
internal suspend fun Player.onJumps(action: suspend () -> Unit) {
    var last = position
    var lastTime = System.nanoTime()
    snapshotFlow { position }.collect { position ->
        val now = System.nanoTime()
        val expected = last + if (isPlaying) (now - lastTime) / 1e9 else 0.0
        last = position
        lastTime = now
        if (abs(position - expected) > 1.5) action()
    }
}
