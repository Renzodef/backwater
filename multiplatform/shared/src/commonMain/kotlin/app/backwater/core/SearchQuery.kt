package app.backwater.core

/** Turns what someone typed or said into the queries worth sending to the server, best first. */
object SearchQuery {
    private val fillers = setOf(
        "play", "search", "find", "for", "by", "from", "the", "song", "songs", "album", "artist", "playlist",
        "metti", "riproduci", "suona", "cerca", "ascolta", "fammi", "sentire", "canzone", "canzoni", "brano", "brani", "artista",
        "di", "del", "dello", "della", "dei", "degli", "delle", "dell", "da", "dal", "dai", "dagli",
        "il", "lo", "la", "i", "gli", "le", "l",
    )

    fun candidates(text: String): List<String> {
        val words = text.split(Regex("\\s+")).filter { it.isNotEmpty() }
        val full = words.joinToString(" ")
        if (full.isEmpty()) return emptyList()
        val core = words.flatMap { it.split('\'', '’') }
            .map { word -> word.trim { !it.isLetterOrDigit() } }
            .filter { it.isNotEmpty() && it.lowercase() !in fillers }
            .joinToString(" ")
        return if (core.isEmpty() || core.equals(full, ignoreCase = true)) listOf(full) else listOf(full, core)
    }
}
