package app.backwater.android

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.os.Looper
import android.os.ParcelFileDescriptor
import androidx.compose.ui.graphics.asAndroidBitmap
import app.backwater.app.CoverDetail
import app.backwater.app.isReadyForRequest
import java.io.File
import java.io.FileNotFoundException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/** Gives covers to a car or to the system. Only programs that got a permission from the player can read them. */
class CoverProvider : ContentProvider() {
    override fun onCreate() = true

    override fun getType(uri: Uri) = "image/*"

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        val id = uri.lastPathSegment
        // The covers are kept by the main thread, so that one cannot wait for them.
        if (id == null || mode != "r" || Looper.getMainLooper().isCurrentThread) throw FileNotFoundException("$uri")
        val app = context!!.applicationContext as BackwaterApplication
        val file = runBlocking { withTimeoutOrNull(PATIENCE) { withContext(Dispatchers.Main) { app.cover(id) } } } ?: throw FileNotFoundException("$uri")
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    private suspend fun BackwaterApplication.cover(id: String): File? {
        start()
        if (!model.isReadyForRequest()) return null
        model.covers.file(id, CoverDetail.Medium)?.let { return it.toFile() }
        // The heart of the favorites is drawn, not loaded.
        val picture = model.covers.load(id, CoverDetail.Medium)?.asAndroidBitmap() ?: return null
        return withContext(Dispatchers.IO) {
            File(cacheDir, "drawn-cover.png").also { file -> if (!file.exists()) file.outputStream().use { picture.compress(Bitmap.CompressFormat.PNG, 100, it) } }
        }
    }

    override fun query(uri: Uri, projection: Array<out String>?, selection: String?, arguments: Array<out String>?, order: String?) = null
    override fun insert(uri: Uri, values: ContentValues?) = null
    override fun update(uri: Uri, values: ContentValues?, selection: String?, arguments: Array<out String>?) = 0
    override fun delete(uri: Uri, selection: String?, arguments: Array<out String>?) = 0

    companion object {
        private const val PATIENCE = 20_000L

        private fun root(context: Context): Uri = Uri.Builder().scheme("content").authority(context.packageName + ".covers").build()

        fun address(context: Context, coverId: String): Uri = root(context).buildUpon().appendPath("cover").appendPath(coverId).build()

        /** Lets a program read the covers until the phone restarts. */
        fun open(context: Context, reader: String) {
            try {
                context.grantUriPermission(reader, Uri.withAppendedPath(root(context), "cover"), Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PREFIX_URI_PERMISSION)
            } catch (_: SecurityException) {
                // It shows the music without covers.
            }
        }
    }
}
