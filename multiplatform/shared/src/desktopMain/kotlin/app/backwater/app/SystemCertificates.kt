package app.backwater.app

import java.io.File
import java.io.IOException
import java.security.GeneralSecurityException
import java.security.KeyStore
import java.security.cert.CertificateException
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import javax.net.ssl.SSLContext
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager
import okhttp3.OkHttpClient

/**
 * Java brings its own list of authorities. The certificate that someone made for the server at home is not in it,
 * but it is known to the system once it has been installed there.
 */
internal object SystemCertificates {
    /** Debian and Ubuntu, Fedora, openSUSE, Arch and Alpine. */
    private val bundles = listOf(
        "/etc/ssl/certs/ca-certificates.crt", "/etc/pki/tls/certs/ca-bundle.crt", "/etc/ssl/ca-bundle.pem", "/etc/ssl/cert.pem",
    )

    /** Null when the system has none that can be read. */
    fun read(): KeyStore? = try {
        when (DesktopSystem.current) {
            DesktopSystem.Windows -> KeyStore.getInstance("Windows-ROOT").apply { load(null, null) }
            DesktopSystem.Linux -> bundles.map(::File).firstOrNull(File::canRead)?.let(::bundle)
            DesktopSystem.Mac -> null
        }
    } catch (_: GeneralSecurityException) {
        null
    } catch (_: IOException) {
        null
    }

    fun bundle(file: File): KeyStore = KeyStore.getInstance(KeyStore.getDefaultType()).apply {
        load(null, null)
        file.inputStream().buffered().use { CertificateFactory.getInstance("X.509").generateCertificates(it) }
            .forEachIndexed { index, certificate -> setCertificateEntry(index.toString(), certificate) }
    }
}

/** Trusts what one of them trusts. */
internal class AnyTrust(private val managers: List<X509TrustManager>) : X509TrustManager {
    override fun checkServerTrusted(chain: Array<X509Certificate>, kind: String) = ask { checkServerTrusted(chain, kind) }

    override fun checkClientTrusted(chain: Array<X509Certificate>, kind: String) = ask { checkClientTrusted(chain, kind) }

    override fun getAcceptedIssuers(): Array<X509Certificate> = managers.flatMap { it.acceptedIssuers.asList() }.distinct().toTypedArray()

    private fun ask(question: X509TrustManager.() -> Unit) {
        var refusal: CertificateException? = null
        for (manager in managers) {
            try {
                return manager.question()
            } catch (error: CertificateException) {
                if (refusal == null) refusal = error
            }
        }
        throw refusal ?: CertificateException("Nobody knows this certificate")
    }
}

private fun trust(store: KeyStore?): X509TrustManager =
    TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm()).apply { init(store) }.trustManagers.filterIsInstance<X509TrustManager>().first()

/** Asks Java first, then the system. */
internal fun OkHttpClient.trustingTheSystem(certificates: KeyStore? = SystemCertificates.read()): OkHttpClient {
    if (certificates == null) return this
    val both = AnyTrust(listOf(trust(null), trust(certificates)))
    val context = SSLContext.getInstance("TLS").apply { init(null, arrayOf(both), null) }
    return newBuilder().sslSocketFactory(context.socketFactory, both).build()
}
