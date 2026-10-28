package org.koitharu.kotatsu.sourcehealth.probe

import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import dagger.hilt.android.qualifiers.ApplicationContext
import org.koitharu.kotatsu.core.os.NetworkState
import org.koitharu.kotatsu.core.util.ext.isPowerSaveMode
import javax.inject.Inject
import javax.inject.Singleton

enum class SourceScanKind {
	PRIORITIZED,
	EXHAUSTIVE,
}

enum class SourceScanSafetyIssue {
	OFFLINE,
	DATA_SAVER,
	METERED_NETWORK,
	POWER_SAVER,
	LOW_BATTERY,
}

data class SourceScanEnvironmentSnapshot(
	val isOnline: Boolean,
	val isMetered: Boolean,
	val isDataSaverRestricted: Boolean,
	val isPowerSaveMode: Boolean,
	val batteryPercent: Int?,
	val isCharging: Boolean,
)

fun interface SourceScanEnvironment {

	fun snapshot(): SourceScanEnvironmentSnapshot
}

class SourceScanSafetyException(
	val issue: SourceScanSafetyIssue,
) : IllegalStateException("Source scan blocked: $issue")

@Singleton
class SourceScanSafetyPolicy @Inject constructor(
	private val environment: SourceScanEnvironment,
) {

	fun currentIssue(kind: SourceScanKind): SourceScanSafetyIssue? {
		val state = environment.snapshot()
		if (!state.isOnline) return SourceScanSafetyIssue.OFFLINE
		if (state.isDataSaverRestricted) return SourceScanSafetyIssue.DATA_SAVER
		if (kind != SourceScanKind.EXHAUSTIVE) return null
		if (state.isMetered) return SourceScanSafetyIssue.METERED_NETWORK
		if (state.isPowerSaveMode) return SourceScanSafetyIssue.POWER_SAVER
		if (!state.isCharging && state.batteryPercent != null && state.batteryPercent < LOW_BATTERY_PERCENT) {
			return SourceScanSafetyIssue.LOW_BATTERY
		}
		return null
	}

	fun requireAllowed(kind: SourceScanKind) {
		currentIssue(kind)?.let { throw SourceScanSafetyException(it) }
	}

	private companion object {
		const val LOW_BATTERY_PERCENT = 20
	}
}

@Singleton
class AndroidSourceScanEnvironment @Inject constructor(
	@ApplicationContext private val context: Context,
	private val networkState: NetworkState,
) : SourceScanEnvironment {

	override fun snapshot(): SourceScanEnvironmentSnapshot {
		val battery = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
		val level = battery?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
		val scale = battery?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
		val status = battery?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
		val plugged = battery?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0
		return SourceScanEnvironmentSnapshot(
			isOnline = networkState.isOnline(),
			isMetered = networkState.isMetered(),
			isDataSaverRestricted = networkState.isRestricted(),
			isPowerSaveMode = context.isPowerSaveMode(),
			batteryPercent = if (level >= 0 && scale > 0) level * 100 / scale else null,
			isCharging = plugged != 0 || status == BatteryManager.BATTERY_STATUS_CHARGING ||
				status == BatteryManager.BATTERY_STATUS_FULL,
		)
	}
}
