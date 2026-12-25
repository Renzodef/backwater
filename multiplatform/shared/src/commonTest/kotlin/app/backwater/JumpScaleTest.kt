package app.backwater

import app.backwater.ui.JumpScale
import kotlin.test.Test
import kotlin.test.assertEquals

class JumpScaleTest {
    @Test
    fun aMarkLeadsToItsOwnStop() {
        for (count in listOf(4, 12, 27, 180)) {
            val scale = JumpScale(height = 480.0, count = count, step = 24.0)
            assertEquals(minOf(count, 20), scale.slots)
            val stops = List(scale.slots, scale::stopOfSlot)
            assertEquals(stops, List(scale.slots) { scale.stopAt((it + 0.5) * scale.height / scale.slots) })
            assertEquals(0, stops.first())
            assertEquals(count - 1, stops.last())
            assertEquals(stops.distinct().sorted(), stops)
        }
    }

    @Test
    fun aFingerReachesEveryStop() {
        val scale = JumpScale(height = 480.0, count = 100, step = 24.0)
        assertEquals((0 until 100).toSet(), (-10..490).map { scale.stopAt(it.toDouble()) }.toSet())
        for (stop in 0 until 100) assertEquals(stop, scale.stopAt(scale.position(stop)))
    }

    @Test
    fun noLetterIsLeftOut() {
        val scale = JumpScale(height = 480.0, count = 27, step = 15.0)
        assertEquals((0 until 27).toList(), List(scale.slots, scale::stopOfSlot))
    }

    @Test
    fun isCalmWithoutRoom() {
        assertEquals(0, JumpScale(height = 0.0, count = 5, step = 24.0).stopAt(10.0))
        assertEquals(0, JumpScale(height = 100.0, count = 1, step = 24.0).stopAt(10.0))
    }
}
