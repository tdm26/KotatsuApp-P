package org.koitharu.kotatsu.settings.sources.health

import android.app.Notification
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.PowerManager
import androidx.core.app.NotificationChannelCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.PendingIntentCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import androidx.lifecycle.lifecycleScope
import dagger.hilt.android.AndroidEntryPoint
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.launch
import org.koitharu.kotatsu.R
import org.koitharu.kotatsu.core.ui.BaseService
import org.koitharu.kotatsu.core.util.ext.checkNotificationPermission
import org.koitharu.kotatsu.core.util.ext.printStackTraceDebug
import org.koitharu.kotatsu.sourcehealth.probe.SourceScanState
import java.util.concurrent.TimeUnit
import javax.inject.Inject

/**
 * Keeps a user-started Source Health scan alive while its activity is stopped
 * or destroyed. The actual scan and its durable in-process state are owned by
 * [SourceHealthScanSession]; this service supplies Android's foreground-work
 * contract and notification controls.
 */
@AndroidEntryPoint
class SourceHealthScanService : BaseService() {

	@Inject
	lateinit var scanSession: SourceHealthScanSession

	private lateinit var notificationManager: NotificationManagerCompat
	private var wakeLock: PowerManager.WakeLock? = null

	override fun onCreate() {
		super.onCreate()
		notificationManager = NotificationManagerCompat.from(this)
		createNotificationChannel()
		ServiceCompat.startForeground(
			this,
			NOTIFICATION_ID,
			buildNotification(null, null),
			ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
		)
		acquireWakeLock()
		lifecycleScope.launch {
			combine(scanSession.scanState, scanSession.progress, ::Pair).collect { (state, progress) ->
				if (state == null) {
					ServiceCompat.stopForeground(
						this@SourceHealthScanService,
						ServiceCompat.STOP_FOREGROUND_REMOVE,
					)
					stopSelf()
				} else if (checkNotificationPermission(CHANNEL_ID)) {
					notificationManager.notify(NOTIFICATION_ID, buildNotification(state, progress))
				}
			}
		}
	}

	override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
		super.onStartCommand(intent, flags, startId)
		when (intent?.action) {
			ACTION_CANCEL -> scanSession.cancel()
			ACTION_PAUSE -> scanSession.pause()
			ACTION_RESUME -> scanSession.resume()
		}
		return Service.START_NOT_STICKY
	}

	override fun onDestroy() {
		wakeLock?.let { if (it.isHeld) it.release() }
		wakeLock = null
		super.onDestroy()
	}

	private fun createNotificationChannel() {
		val channel = NotificationChannelCompat.Builder(CHANNEL_ID, NotificationManagerCompat.IMPORTANCE_LOW)
			.setName(getString(R.string.source_health_scan_notification_channel))
			.setShowBadge(false)
			.setVibrationEnabled(false)
			.setSound(null, null)
			.setLightsEnabled(false)
			.build()
		notificationManager.createNotificationChannel(channel)
	}

	private fun buildNotification(
		state: SourceScanState?,
		progress: SourceHealthOperationProgress?,
	): Notification {
		val contentText = when {
			state == SourceScanState.PAUSED && progress != null -> getString(
				R.string.source_health_scan_notification_paused,
				progress.completed,
				progress.total,
			)
			state == SourceScanState.CANCELLED -> getString(R.string.source_health_scan_notification_canceling)
			progress?.phase == SourceHealthOperationPhase.AUTO_FIXING -> getString(
				R.string.source_health_auto_fix_progress,
				progress.completed,
				progress.total,
				progress.currentSourceId.orEmpty(),
			)
			progress != null -> getString(
				R.string.source_health_scan_progress,
				progress.completed,
				progress.total,
			)
			else -> getString(R.string.source_health_scan_notification_preparing)
		}
		return NotificationCompat.Builder(this, CHANNEL_ID)
			.setContentTitle(getString(R.string.source_health_scan_notification_title))
			.setContentText(contentText)
			.setContentIntent(openSourceHealthIntent())
			.setSmallIcon(R.drawable.ic_stat_auto_fix)
			.setPriority(NotificationCompat.PRIORITY_LOW)
			.setCategory(NotificationCompat.CATEGORY_PROGRESS)
			.setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
			.setOnlyAlertOnce(true)
			.setOngoing(true)
			.setSilent(true)
			.apply {
				if (progress != null) {
					setProgress(progress.total.coerceAtLeast(1), progress.completed, false)
				} else {
					setProgress(0, 0, true)
				}
				when {
					state == SourceScanState.RUNNING && progress?.phase == SourceHealthOperationPhase.SCANNING -> addAction(
						android.R.drawable.ic_media_pause,
						getString(R.string.pause),
						serviceAction(ACTION_PAUSE, REQUEST_PAUSE),
					)
					state == SourceScanState.PAUSED -> addAction(
						android.R.drawable.ic_media_play,
						getString(R.string.resume),
						serviceAction(ACTION_RESUME, REQUEST_RESUME),
					)
					else -> Unit
				}
				if (state != SourceScanState.CANCELLED) {
					addAction(
						android.R.drawable.ic_menu_close_clear_cancel,
						getString(android.R.string.cancel),
						serviceAction(ACTION_CANCEL, REQUEST_CANCEL),
					)
				}
			}
			.build()
	}

	private fun openSourceHealthIntent(): PendingIntent? = PendingIntentCompat.getActivity(
		this,
		REQUEST_OPEN,
		Intent(this, SourceHealthActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP),
		PendingIntent.FLAG_UPDATE_CURRENT,
		false,
	)

	private fun serviceAction(action: String, requestCode: Int): PendingIntent? = PendingIntentCompat.getService(
		this,
		requestCode,
		Intent(this, SourceHealthScanService::class.java).setAction(action),
		PendingIntent.FLAG_UPDATE_CURRENT,
		false,
	)

	private fun acquireWakeLock() {
		val manager = getSystemService(PowerManager::class.java) ?: return
		if (!manager.isWakeLockLevelSupported(PowerManager.PARTIAL_WAKE_LOCK)) return
		wakeLock = manager.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, WAKE_LOCK_TAG).apply {
			setReferenceCounted(false)
			acquire(TimeUnit.HOURS.toMillis(6))
		}
	}

	companion object {

		private const val CHANNEL_ID = "source_health_scan"
		private const val NOTIFICATION_ID = 43
		private const val WAKE_LOCK_TAG = "Kotatsu:SourceHealthScan"
		private const val ACTION_CANCEL = "org.koitharu.kotatsu.action.CANCEL_SOURCE_HEALTH_SCAN"
		private const val ACTION_PAUSE = "org.koitharu.kotatsu.action.PAUSE_SOURCE_HEALTH_SCAN"
		private const val ACTION_RESUME = "org.koitharu.kotatsu.action.RESUME_SOURCE_HEALTH_SCAN"
		private const val REQUEST_OPEN = 430
		private const val REQUEST_CANCEL = 431
		private const val REQUEST_PAUSE = 432
		private const val REQUEST_RESUME = 433

		fun start(context: Context): Boolean = try {
			ContextCompat.startForegroundService(context, Intent(context, SourceHealthScanService::class.java))
			true
		} catch (e: Exception) {
			e.printStackTraceDebug()
			false
		}
	}
}
