package app.backwater.core

import kotlin.math.pow

object EvenVolume {
    /**
     * What a typical modern recording needs. Songs without tags get it too, otherwise they
     * would play much louder than the ones that were turned down.
     */
    const val TYPICAL_GAIN = -8.0

    /**
     * Volume between 0 and 1. Loud songs are turned down, quiet ones are left alone.
     * An album that plays as a whole is lowered as a whole, so its quiet songs stay quieter than its loud ones.
     */
    fun volume(song: Song, inAlbum: Boolean): Float {
        val info = song.replayGain
        val measured = if (inAlbum) info?.album ?: info?.track else info?.track ?: info?.album
        val gain = (measured ?: info?.fallbackGain ?: TYPICAL_GAIN) + (info?.baseGain ?: 0.0)
        return 10.0.pow(gain / 20).coerceIn(0.05, 1.0).toFloat()
    }
}
