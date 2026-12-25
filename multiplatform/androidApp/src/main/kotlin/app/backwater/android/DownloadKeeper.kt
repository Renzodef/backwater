package app.backwater.android

import android.Manifest
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.annotation.VisibleForTesting
import androidx.compose.runtime.snapshotFlow
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import app.backwater.app.isReadyForRequest
import kotlin.math.roundToInt
import kotlin.time.Duration.Companion.hours
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * Lets downloads go on without the app. The files are fetched by the same code as always: what this adds is a reason
 * for Android to keep the app alive, a network to do it with, and another start after the network was lost.
 *
 * Since Android 14 that is a transfer that the user has started. Before, it is a service with a notification. When
 * the app is not on the screen it may start neither, so an ordinary job does what it can in the time it gets.
 */
class DownloadKeeper(private val app: BackwaterApplication) {
    private data class State(val isWanted: Boolean, val isVisible: Boolean, val usesMobile: Boolean)

    private val scheduler = app.getSystemService(JobScheduler::class.java)
    private var usedMobile: Boolean? = null
    private var wasWanted = false

    fun watch() = app.scope.launch {
        val downloads = app.model.downloads
        snapshotFlow {
            val preferences = app.model.preferences
            State(!preferences.isOffline && (downloads.work != null || downloads.isCutOff), app.isVisible, preferences.downloadsOnMobile)
        }.collect(::update)
    }

    private fun update(state: State) {
        if (!state.isWanted) {
            // At first the app does not know yet what is unfinished, and a job may just have started it for that.
            if (wasWanted) listOf(TRANSFER, ORDINARY).forEach(scheduler::cancel)
            wasWanted = false
            return
        }
        wasWanted = true
        app.makeChannels()
        val hasOtherRules = usedMobile != null && usedMobile != state.usesMobile
        usedMobile = state.usesMobile
        when {
            state.isVisible && hasTransfers -> schedule(TRANSFER, state.usesMobile, hasOtherRules)
            state.isVisible -> if (!DownloadService.isRunning) startService(state.usesMobile)
            scheduler.getPendingJob(TRANSFER) == null && !DownloadService.isRunning -> schedule(ORDINARY, state.usesMobile, hasOtherRules)
        }
    }

    private fun startService(usesMobile: Boolean) = try {
        ContextCompat.startForegroundService(app, Intent(app, DownloadService::class.java))
    } catch (_: IllegalStateException) {
        // The app has left the screen in this moment.
        schedule(ORDINARY, usesMobile, isNew = false)
    }

    /** A job that is there already goes on, because another one with the same number would end it. */
    private fun schedule(id: Int, usesMobile: Boolean, isNew: Boolean) {
        if (!isNew && scheduler.getPendingJob(id) != null) return
        scheduler.schedule(job(app, id, usesMobile))
    }

    companion object {
        const val TRANSFER = 1
        const val ORDINARY = 2
        const val NOTIFICATION = 2001

        /** Lets a new phone behave like an older one. */
        @VisibleForTesting var actsLikeAndroid13 = false

        val hasTransfers: Boolean get() = Build.VERSION.SDK_INT >= 34 && !actsLikeAndroid13

        fun job(context: Context, id: Int, usesMobile: Boolean): JobInfo {
            // A home server may only be reached through a VPN, and may have a network that does not lead to the internet.
            val network = NetworkRequest.Builder().removeCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
            if (!usesMobile) network.addTransportType(NetworkCapabilities.TRANSPORT_WIFI).addTransportType(NetworkCapabilities.TRANSPORT_ETHERNET)
            val job = JobInfo.Builder(id, ComponentName(context, DownloadJob::class.java)).setBackoffCriteria(30_000, JobInfo.BACKOFF_POLICY_EXPONENTIAL)
            if (Build.VERSION.SDK_INT >= 28) {
                job.setRequiredNetwork(network.build())
                job.setEstimatedNetworkBytes(JobInfo.NETWORK_BYTES_UNKNOWN.toLong(), JobInfo.NETWORK_BYTES_UNKNOWN.toLong())
            } else {
                job.setRequiredNetworkType(if (usesMobile) JobInfo.NETWORK_TYPE_ANY else JobInfo.NETWORK_TYPE_UNMETERED)
            }
            if (Build.VERSION.SDK_INT >= 34 && id == TRANSFER) job.setUserInitiated(true)
            return job.build()
        }

        /**
         * Returns when everything has arrived, or when it makes no sense to go on now. True when it should be tried again later.
         * [show] is called every second with what the notification says.
         */
        suspend fun work(app: BackwaterApplication, show: (Notification) -> Unit): Boolean {
            app.start()
            if (!app.model.isReadyForRequest()) return false
            val downloads = app.model.downloads
            if (downloads.isCutOff && !downloads.isMoving) downloads.retryFailed()
            var silence = 0
            while (true) {
                val work = downloads.work ?: return downloads.isCutOff
                show(notification(app, work.arrived + 1, work.total, work.progress))
                // The user wants no connection now. When that ends, the keeper starts this again.
                if (app.model.preferences.isOffline) return false
                if (downloads.isMoving) silence = 0 else silence++
                // With a network that may not be used, the job for later knows which one to wait for.
                if (silence >= if (app.model.isWaitingForWifi) 5 else 180) return true
                if (silence % 20 == 19) {
                    app.model.findServer()
                    downloads.startNext()
                }
                delay(1.seconds)
            }
        }

        fun notification(app: BackwaterApplication, place: Int, total: Int, progress: Float): Notification {
            val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            return NotificationCompat.Builder(app, BackwaterApplication.DOWNLOADS)
                .setSmallIcon(R.drawable.ic_download)
                .setContentTitle(app.getString(R.string.downloading))
                .setContentText(if (total > 1) app.getString(R.string.song_of, place.coerceAtMost(total), total) else null)
                .setProgress(100, (progress * 100).roundToInt(), false)
                .setOngoing(true).setSilent(true).setOnlyAlertOnce(true).setShowWhen(false)
                .setCategory(NotificationCompat.CATEGORY_PROGRESS)
                .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
                .setContentIntent(PendingIntent.getActivity(app, 0, Intent(app, MainActivity::class.java), flags))
                .addAction(0, app.getString(R.string.cancel), PendingIntent.getBroadcast(app, 0, Intent(app, CancelDownloads::class.java), flags))
                .build()
        }

        fun mayNotify(context: Context): Boolean =
            Build.VERSION.SDK_INT < 33 || context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
    }
}

class DownloadJob : JobService() {
    private var work: Job? = null

    override fun onStartJob(parameters: JobParameters): Boolean {
        val app = application as BackwaterApplication
        app.makeChannels()
        val manager = getSystemService(NotificationManager::class.java)
        fun show(notification: Notification) {
            // Since Android 14 the notification belongs to the job, and leaves with it.
            if (Build.VERSION.SDK_INT >= 34) setNotification(parameters, DownloadKeeper.NOTIFICATION, notification, JOB_END_NOTIFICATION_POLICY_REMOVE)
            else if (DownloadKeeper.mayNotify(this)) manager.notify(DownloadKeeper.NOTIFICATION, notification)
        }
        // A transfer has to show itself at once.
        show(DownloadKeeper.notification(app, 1, 1, 0f))
        work = app.scope.launch {
            val comesBack = DownloadKeeper.work(app, ::show)
            if (Build.VERSION.SDK_INT < 34) manager.cancel(DownloadKeeper.NOTIFICATION)
            jobFinished(parameters, comesBack)
        }
        return true
    }

    /** The network is gone, or the time is over. What is running goes on for as long as the app is there. */
    override fun onStopJob(parameters: JobParameters): Boolean {
        work?.cancel()
        if (Build.VERSION.SDK_INT < 34) getSystemService(NotificationManager::class.java).cancel(DownloadKeeper.NOTIFICATION)
        val downloads = (application as BackwaterApplication).model.downloads
        val isStoppedByUser = Build.VERSION.SDK_INT >= 31 && parameters.stopReason == JobParameters.STOP_REASON_USER
        return !isStoppedByUser && (downloads.work != null || downloads.isCutOff)
    }
}

/** Android 8 to 13 have no transfers yet. */
class DownloadService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val app = application as BackwaterApplication
        app.makeChannels()
        val type = if (Build.VERSION.SDK_INT >= 29) ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC else 0
        fun show(notification: Notification) = ServiceCompat.startForeground(this, DownloadKeeper.NOTIFICATION, notification, type)
        show(DownloadKeeper.notification(app, 1, 1, 0f))
        if (isRunning) return START_NOT_STICKY
        isRunning = true
        val lock = getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "backwater:downloads").apply { acquire(6.hours.inWholeMilliseconds) }
        app.scope.launch {
            val comesBack = try {
                DownloadKeeper.work(app, ::show)
            } finally {
                isRunning = false
                if (lock.isHeld) lock.release()
            }
            if (comesBack) getSystemService(JobScheduler::class.java).schedule(DownloadKeeper.job(app, DownloadKeeper.ORDINARY, app.model.preferences.downloadsOnMobile))
            ServiceCompat.stopForeground(this@DownloadService, ServiceCompat.STOP_FOREGROUND_REMOVE)
            stopSelf()
        }
        return START_NOT_STICKY
    }

    companion object {
        var isRunning = false
            private set
    }
}

/** The button in the notification. */
class CancelDownloads : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = (context.applicationContext as BackwaterApplication).model.downloads.cancelUnfinished()
}
