package app.backwater

import app.backwater.app.Store
import java.nio.file.Files
import kotlin.coroutines.CoroutineContext
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Runnable
import kotlinx.coroutines.launch
import kotlinx.serialization.builtins.serializer
import okio.FileSystem
import okio.Path.Companion.toOkioPath

class StoreTest {
    /** Several threads may take up their work in any order. This one always starts with what came last. */
    private class LastFirst : CoroutineDispatcher() {
        private val waiting = ArrayDeque<Runnable>()

        override fun dispatch(context: CoroutineContext, block: Runnable) = waiting.addLast(block)

        fun runAll() {
            while (waiting.isNotEmpty()) waiting.removeLast().run()
        }
    }

    private fun use(actions: (Store, CoroutineScope, LastFirst) -> Unit) {
        val folder = Files.createTempDirectory("store").toFile()
        val threads = LastFirst()
        try {
            actions(Store(FileSystem.SYSTEM, folder.toOkioPath(), threads), CoroutineScope(Dispatchers.Unconfined), threads)
        } finally {
            folder.deleteRecursively()
        }
    }

    @Test
    fun theLastValueStays() = use { store, scope, threads ->
        for (value in 1..5) scope.launch { store.write("songs", Int.serializer(), value) }
        threads.runAll()
        assertEquals(5, store.readNow("songs", Int.serializer()))
    }

    @Test
    fun whatIsRemovedDoesNotComeBack() = use { store, scope, threads ->
        scope.launch { store.write("songs", Int.serializer(), 1) }
        scope.launch { store.remove("songs") }
        threads.runAll()
        assertNull(store.readNow("songs", Int.serializer()))
    }
}
