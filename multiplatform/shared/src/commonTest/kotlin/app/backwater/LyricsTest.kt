package app.backwater

import app.backwater.core.Lyrics
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class LyricsTest {
    @Test fun parsesTimestampsOffsetsAndRepeatedLines() {
        val lyrics = assertNotNull(Lyrics.parse("[ar: Someone]\n[offset: 500]\n[00:12.50]First line\n[00:20.00][01:10.00]Chorus\n[00:16]Second line"))
        assertTrue(lyrics.isSynced)
        assertEquals(listOf("First line", "Second line", "Chorus", "Chorus"), lyrics.lines.map { it.text })
        assertEquals(listOf<Double?>(12.0, 15.5, 19.5, 69.5), lyrics.lines.map { it.start })
    }

    @Test fun plainTextStaysUnsynced() {
        val lyrics = assertNotNull(Lyrics.parse("one\n\ntwo"))
        assertFalse(lyrics.isSynced)
        assertEquals(listOf("one", "two"), lyrics.lines.map { it.text })
        assertNull(lyrics.lineIndex(10.0))
        assertNull(lyrics.wait(10.0))
        assertNull(Lyrics.parse("  \n "))
    }

    @Test fun findsCurrentLineByTime() {
        val lyrics = assertNotNull(Lyrics.parse("[00:05.00]a\n[00:10.00]b\n[00:15.00]c"))
        assertNull(lyrics.lineIndex(0.0))
        assertEquals(0, lyrics.lineIndex(5.0))
        assertEquals(0, lyrics.lineIndex(9.99))
        assertEquals(1, lyrics.lineIndex(10.0))
        assertEquals(2, lyrics.lineIndex(500.0))
        assertEquals(5.0, lyrics.wait(0.0))
        assertEquals(0.5, lyrics.wait(9.5))
        assertNull(lyrics.wait(15.0))
    }
}
