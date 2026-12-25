@file:androidx.annotation.OptIn(UnstableApi::class)

package app.backwater.android

import android.content.Context
import android.content.Intent
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.MediaButtonReceiver

/** The play button of a headset or of the system, after the app was closed. */
class PlayButtonReceiver : MediaButtonReceiver() {
    /** Nobody is signed in, so there is no music that could start. */
    override fun shouldStartForegroundService(context: Context, intent: Intent): Boolean = (context.applicationContext as BackwaterApplication).hasAccount
}
