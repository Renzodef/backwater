package app.backwater

import app.backwater.app.DesktopSystem
import app.backwater.app.SystemCertificates
import app.backwater.app.httpClient
import app.backwater.app.trustingTheSystem
import com.sun.net.httpserver.HttpsConfigurator
import com.sun.net.httpserver.HttpsServer
import java.io.File
import java.net.InetAddress
import java.net.InetSocketAddress
import java.nio.file.Files
import java.security.KeyStore
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLHandshakeException
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNotNull
import kotlin.test.assertTrue
import okhttp3.OkHttpClient
import okhttp3.Request

/** A server at home with a certificate that its owner made. */
class CertificatesTest {
    private val folder: File = Files.createTempDirectory("certificates").toFile()
    private val certificate = folder.resolve("home.pem")
    private lateinit var server: HttpsServer

    private fun run(vararg command: String): Int {
        val process = ProcessBuilder(*command).redirectErrorStream(true).start()
        val output = process.inputStream.bufferedReader().readText()
        return process.waitFor().also { if (it != 0) println(output) }
    }

    @BeforeTest
    fun start() {
        val keytool = File(System.getProperty("java.home"), "bin/keytool").path
        val keys = folder.resolve("home.p12")
        val word = "invented"
        assertEquals(0, run(
            keytool, "-genkeypair", "-keystore", keys.path, "-storetype", "PKCS12", "-storepass", word, "-alias", "home", "-keyalg", "EC",
            "-dname", "CN=Backwater test", "-ext", "san=dns:localhost,ip:127.0.0.1", "-validity", "2",
        ))
        assertEquals(0, run(keytool, "-exportcert", "-rfc", "-keystore", keys.path, "-storepass", word, "-alias", "home", "-file", certificate.path))
        val store = KeyStore.getInstance("PKCS12").apply { keys.inputStream().use { load(it, word.toCharArray()) } }
        val managers = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm()).apply { init(store, word.toCharArray()) }.keyManagers
        server = HttpsServer.create(InetSocketAddress(InetAddress.getLoopbackAddress(), 0), 0)
        server.httpsConfigurator = HttpsConfigurator(SSLContext.getInstance("TLS").apply { init(managers, null, null) })
        server.createContext("/") { exchange ->
            exchange.sendResponseHeaders(200, 5)
            exchange.responseBody.use { it.write("music".toByteArray()) }
        }
        server.start()
    }

    @AfterTest
    fun stop() {
        server.stop(0)
        folder.deleteRecursively()
    }

    private fun OkHttpClient.ask(): String = newCall(Request.Builder().url("https://127.0.0.1:${server.address.port}/").build()).execute().use { it.body.string() }

    @Test
    fun aKnownCertificateIsEnough() {
        val client = httpClient("1.0.0")
        assertFailsWith<SSLHandshakeException> { client.ask() }
        assertEquals("music", client.trustingTheSystem(SystemCertificates.bundle(certificate)).ask())
    }

    @Test
    fun anUnknownCertificateIsStillRefused() {
        assertFailsWith<SSLHandshakeException> { httpClient("1.0.0").trustingTheSystem().ask() }
    }

    @Test
    fun theSystemHasCertificates() {
        if (DesktopSystem.current == DesktopSystem.Mac) return
        assertTrue(assertNotNull(SystemCertificates.read()).size() > 5)
    }

    /** Changes what the computer trusts, so only on the build server. */
    @Test
    fun windowsKnowsWhatWasInstalled() {
        if (DesktopSystem.current != DesktopSystem.Windows || System.getenv("CI") == null) return
        assertEquals(0, run("certutil", "-f", "-addstore", "Root", certificate.path))
        try {
            assertEquals("music", httpClient("1.0.0").trustingTheSystem().ask())
        } finally {
            run("certutil", "-delstore", "Root", "Backwater test")
        }
    }
}
