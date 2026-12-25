package app.backwater.desktop

import java.io.File
import java.io.IOException
import java.net.StandardProtocolFamily
import java.net.UnixDomainSocketAddress
import java.nio.channels.ServerSocketChannel
import java.nio.channels.SocketChannel
import kotlin.concurrent.thread

/** One app at a time, because two would write the same files. Starting it again shows the window that is there. */
class SingleInstance private constructor(private val channel: ServerSocketChannel?, private val file: File) : AutoCloseable {
    override fun close() {
        if (channel == null) return
        channel.close()
        file.delete()
    }

    companion object {
        /** Null when the app runs already. It is on the screen then. */
        fun take(file: File, onShow: () -> Unit): SingleInstance? {
            val address = UnixDomainSocketAddress.of(file.path)
            try {
                SocketChannel.open(address).close()
                return null
            } catch (_: IOException) {
                // Nobody answers. What is left of an earlier run can go.
                file.delete()
            } catch (_: UnsupportedOperationException) {
                return SingleInstance(null, file)
            }
            return try {
                file.parentFile.mkdirs()
                val channel = ServerSocketChannel.open(StandardProtocolFamily.UNIX).bind(address)
                thread(isDaemon = true, name = "Single instance") {
                    try {
                        while (true) {
                            channel.accept().close()
                            onShow()
                        }
                    } catch (_: IOException) {
                        // The app is leaving.
                    }
                }
                SingleInstance(channel, file)
            } catch (_: IOException) {
                // Better two apps than none.
                SingleInstance(null, file)
            }
        }
    }
}
