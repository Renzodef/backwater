package app.backwater.core

import kotlin.math.max
import kotlin.math.pow
import kotlinx.serialization.Serializable

@Serializable
data class LyricLine(val id: Int, val start: Double? = null, val text: String)

@Serializable
data class Lyrics(val lines: List<LyricLine>, val isSynced: Boolean, val language: String? = null) {
    fun lineIndex(time: Double): Int? {
        if (!isSynced || lines.isEmpty()) return null
        var low = 0
        var high = lines.size - 1
        var found: Int? = null
        while (low <= high) {
            val middle = (low + high) / 2
            if ((lines[middle].start ?: 0.0) <= time) {
                found = middle
                low = middle + 1
            } else {
                high = middle - 1
            }
        }
        return found
    }

    /** How long it takes until the next line. Null after the last one. */
    fun wait(time: Double): Double? {
        val next = lineIndex(time)?.let { it + 1 } ?: 0
        if (!isSynced) return null
        return lines.getOrNull(next)?.start?.let { it - time }
    }

    companion object {
        private val stamp = Regex("\\[(\\d{1,3}):(\\d{1,2})(?:[.:](\\d{1,3}))?]")
        private val offsetTag = Regex("^\\[offset:\\s*([+-]?\\d+)]$")
        private val otherTag = Regex("^\\[[a-zA-Z]+:.*]$")

        internal fun of(structured: StructuredLyrics): Lyrics {
            val offset = (structured.offset ?: 0.0) / 1000
            val synced = structured.synced == true && structured.line.any { it.start != null }
            if (!synced) {
                parse(structured.line.joinToString("\n") { it.value })?.takeIf { it.isSynced }?.let { return it.copy(language = structured.lang) }
            }
            val lines = structured.line.mapIndexed { index, line ->
                LyricLine(index, if (synced) max(0.0, (line.start ?: 0.0) / 1000 + offset) else null, line.value.trim())
            }
            return Lyrics(lines, synced, structured.lang)
        }

        /** Reads an LRC file. Null when there are no words at all. */
        fun parse(text: String): Lyrics? {
            val timed = mutableListOf<Pair<Double, String>>()
            val plain = mutableListOf<String>()
            var offset = 0.0
            for (raw in text.lineSequence()) {
                val line = raw.trim()
                val shift = offsetTag.find(line)
                if (shift != null) {
                    offset = (shift.groupValues[1].toDoubleOrNull() ?: 0.0) / 1000
                    continue
                }
                if (otherTag.containsMatchIn(line)) continue
                val stamps = stamp.findAll(line).toList()
                if (stamps.isEmpty()) {
                    if (line.isNotEmpty()) plain += line
                    continue
                }
                val content = line.replace(stamp, "").trim()
                for (match in stamps) {
                    val (minutes, seconds, digits) = match.destructured
                    val fraction = if (digits.isEmpty()) 0.0 else digits.toDouble() / 10.0.pow(digits.length)
                    timed += minutes.toDouble() * 60 + seconds.toDouble() + fraction to content
                }
            }
            return when {
                timed.isNotEmpty() -> Lyrics(timed.sortedBy { it.first }.mapIndexed { index, line -> LyricLine(index, max(0.0, line.first - offset), line.second) }, true)
                plain.isNotEmpty() -> Lyrics(plain.mapIndexed { index, line -> LyricLine(index, null, line) }, false)
                else -> null
            }
        }
    }
}
