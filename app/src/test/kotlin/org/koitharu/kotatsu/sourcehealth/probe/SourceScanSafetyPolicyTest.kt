package org.koitharu.kotatsu.sourcehealth.probe

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SourceScanSafetyPolicyTest {

	@Test
	fun `prioritized checks only block unsafe connectivity`() {
		assertEquals(
			SourceScanSafetyIssue.OFFLINE,
			policy(snapshot(isOnline = false)).currentIssue(SourceScanKind.PRIORITIZED),
		)
		assertEquals(
			SourceScanSafetyIssue.DATA_SAVER,
			policy(snapshot(isDataSaverRestricted = true)).currentIssue(SourceScanKind.PRIORITIZED),
		)
		assertNull(
			policy(
				snapshot(
					isMetered = true,
					isPowerSaveMode = true,
					batteryPercent = 5,
				),
			).currentIssue(SourceScanKind.PRIORITIZED),
		)
	}

	@Test
	fun `exhaustive scan requires unmetered power-safe conditions`() {
		assertEquals(
			SourceScanSafetyIssue.METERED_NETWORK,
			policy(snapshot(isMetered = true)).currentIssue(SourceScanKind.EXHAUSTIVE),
		)
		assertEquals(
			SourceScanSafetyIssue.POWER_SAVER,
			policy(snapshot(isPowerSaveMode = true)).currentIssue(SourceScanKind.EXHAUSTIVE),
		)
		assertEquals(
			SourceScanSafetyIssue.LOW_BATTERY,
			policy(snapshot(batteryPercent = 19)).currentIssue(SourceScanKind.EXHAUSTIVE),
		)
		assertNull(
			policy(snapshot(batteryPercent = 5, isCharging = true)).currentIssue(SourceScanKind.EXHAUSTIVE),
		)
	}

	private fun policy(snapshot: SourceScanEnvironmentSnapshot) = SourceScanSafetyPolicy(
		SourceScanEnvironment { snapshot },
	)

	private fun snapshot(
		isOnline: Boolean = true,
		isMetered: Boolean = false,
		isDataSaverRestricted: Boolean = false,
		isPowerSaveMode: Boolean = false,
		batteryPercent: Int? = 100,
		isCharging: Boolean = false,
	) = SourceScanEnvironmentSnapshot(
		isOnline = isOnline,
		isMetered = isMetered,
		isDataSaverRestricted = isDataSaverRestricted,
		isPowerSaveMode = isPowerSaveMode,
		batteryPercent = batteryPercent,
		isCharging = isCharging,
	)
}
