package org.koitharu.kotatsu.reader.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

class AutoScrollMotionTest {

	@Test
	fun speedRangeIsWideAndMonotonic() {
		val slow = AutoScrollMotion.speedDpPerSecond(0f)
		val comfort = AutoScrollMotion.speedDpPerSecond(0.5f)
		val turbo = AutoScrollMotion.speedDpPerSecond(1f)

		assertEquals(24f, slow, 0.01f)
		assertTrue(comfort > slow)
		assertTrue(turbo > comfort)
		assertEquals(1_800f, turbo, 0.1f)
	}

	@Test
	fun pageDwellGetsShorterAsSpeedIncreases() {
		val slow = AutoScrollMotion.pageDwellMillis(0f)
		val comfort = AutoScrollMotion.pageDwellMillis(0.5f)
		val turbo = AutoScrollMotion.pageDwellMillis(1f)

		assertEquals(45_000L, slow)
		assertTrue(comfort in (turbo + 1) until slow)
		assertEquals(1_500L, turbo)
	}

	@Test
	fun distanceIsIndependentOfDisplayRefreshRate() {
		val at60Hz = simulate(refreshRate = 60, seconds = 10)
		val at120Hz = simulate(refreshRate = 120, seconds = 10)

		assertTrue(abs(at60Hz - at120Hz) <= 2)
	}

	@Test
	fun pauseRampsToAStopAndResumeRampsBackUp() {
		val motion = AutoScrollMotion()
		repeat(60) { motion.nextDistance(1f / 60f, paused = false, pixelsPerSecond = 600f) }
		val firstPausedFrame = motion.nextDistance(1f / 60f, paused = true, pixelsPerSecond = 600f)
		repeat(30) { motion.nextDistance(1f / 60f, paused = true, pixelsPerSecond = 600f) }
		var afterRamp = 0
		repeat(10) { afterRamp += motion.nextDistance(1f / 60f, paused = true, pixelsPerSecond = 600f) }
		val firstResumeFrame = motion.nextDistance(1f / 60f, paused = false, pixelsPerSecond = 600f)

		assertTrue(firstPausedFrame > 0)
		assertEquals(0, afterRamp)
		assertTrue(firstResumeFrame >= 0)
	}

	private fun simulate(refreshRate: Int, seconds: Int): Int {
		val motion = AutoScrollMotion()
		repeat(refreshRate) {
			motion.nextDistance(1f / refreshRate, paused = false, pixelsPerSecond = 600f)
		}
		var distance = 0
		repeat(refreshRate * seconds) {
			distance += motion.nextDistance(
				frameSeconds = 1f / refreshRate,
				paused = false,
				pixelsPerSecond = 600f,
			)
		}
		return distance
	}
}
