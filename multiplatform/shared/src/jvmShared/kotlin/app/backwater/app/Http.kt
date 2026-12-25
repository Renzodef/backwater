package app.backwater.app

import app.backwater.core.HttpAnswer
import app.backwater.core.HttpQuestion
import app.backwater.core.HttpTransport
import app.backwater.core.SubsonicError
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.job
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import okhttp3.Call
import okhttp3.Callback
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okio.FileSystem
import okio.Path
import okio.buffer
import okio.use

/** One client for everything, so connections to the server are used again. */
fun httpClient(version: String): OkHttpClient = OkHttpClient.Builder()
    .connectTimeout(12, TimeUnit.SECONDS)
    .readTimeout(30, TimeUnit.SECONDS)
    .addInterceptor { chain ->
        val request = chain.request()
        chain.proceed(if (request.header("User-Agent") != null) request else request.newBuilder().header("User-Agent", "Backwater/$version").build())
    }
    .build()

private suspend fun Call.await(): Response = suspendCancellableCoroutine { continuation ->
    continuation.invokeOnCancellation { cancel() }
    enqueue(object : Callback {
        override fun onFailure(call: Call, e: IOException) = continuation.resumeWithException(e)

        override fun onResponse(call: Call, response: Response) = continuation.resume(response) { _, value, _ -> value.close() }
    })
}

// An answer is there with its head. Its content can take much longer, so it is never read on the thread that asked:
// that may be the one of the screen, and Android ends an app that waits there.

/** Errors arrive as text, often with a successful status. */
private val Response.isText: Boolean
    get() = body.contentType()?.let { it.type == "text" || it.subtype.contains("json") || it.subtype.contains("xml") || it.subtype.contains("html") } ?: false

class OkHttpTransport(private val client: OkHttpClient) : HttpTransport {
    override suspend fun get(url: String, timeoutSeconds: Int): HttpAnswer = withContext(Dispatchers.IO) {
        val seconds = timeoutSeconds.toLong()
        val patient = client.newBuilder().connectTimeout(seconds, TimeUnit.SECONDS).readTimeout(seconds, TimeUnit.SECONDS).build()
        try {
            patient.newCall(Request.Builder().url(url).build()).await().use { answer ->
                HttpAnswer(answer.code, answer.body.bytes(), answer.body.contentType()?.toString())
            }
        } catch (error: IOException) {
            throw SubsonicError.Unreachable(error.message.orEmpty())
        } catch (error: IllegalArgumentException) {
            throw SubsonicError.InvalidServerUrl()
        }
    }

    /** No cookies are kept, so one question cannot be tied to the next. */
    override suspend fun ask(question: HttpQuestion): HttpAnswer = withContext(Dispatchers.IO) {
        val request = Request.Builder().url(question.url)
        question.headers.forEach(request::header)
        // As bytes, because text would get a character set added to its type.
        question.json?.let { request.post(it.encodeToByteArray().toRequestBody("application/json".toMediaType())) }
        val patient = client.newBuilder().callTimeout(15, TimeUnit.SECONDS).build()
        try {
            patient.newCall(request.build()).await().use { answer ->
                HttpAnswer(answer.code, answer.body.bytes(), answer.body.contentType()?.toString(), answer.headers.associate { (name, value) -> name.lowercase() to value })
            }
        } catch (error: IOException) {
            throw SubsonicError.Unreachable(error.message.orEmpty())
        }
    }
}

class OkHttpFetcher(private val client: OkHttpClient, private val files: FileSystem = FileSystem.SYSTEM) : FileFetcher {
    override suspend fun fetch(url: String, target: Path, onProgress: (Float) -> Unit): Long = withContext(Dispatchers.IO) {
        val call = client.newCall(Request.Builder().url(url).build())
        val context = currentCoroutineContext()
        val ending = context.job.invokeOnCompletion { call.cancel() }
        try {
            call.await().use { answer ->
                if (!answer.isSuccessful) throw RefusedFileException("HTTP ${answer.code}", answer.code)
                if (answer.isText) throw RefusedFileException("Not a file")
                val total = answer.body.contentLength()
                var written = 0L
                files.sink(target).buffer().use { sink ->
                    val source = answer.body.source()
                    while (true) {
                        context.ensureActive()
                        val count = source.read(sink.buffer, CHUNK)
                        if (count < 0) break
                        sink.emitCompleteSegments()
                        written += count
                        if (total > 0) onProgress(written.toFloat() / total)
                    }
                }
                if (written == 0L) throw RefusedFileException("Empty file")
                written
            }
        } finally {
            ending.dispose()
        }
    }

    override suspend fun hasSound(url: String): Boolean? = withContext(Dispatchers.IO) {
        try {
            val patient = client.newBuilder().readTimeout(8, TimeUnit.SECONDS).build()
            patient.newCall(Request.Builder().url(url).build()).await().use { answer ->
                when {
                    // Signed out, not allowed, or busy: that says nothing about the music.
                    answer.code in setOf(401, 403, 404, 429, 503) -> null
                    !answer.isSuccessful || answer.isText -> false
                    else -> !answer.body.source().exhausted()
                }
            }
        } catch (_: IOException) {
            null
        }
    }

    private companion object {
        const val CHUNK = 64L * 1024
    }
}
