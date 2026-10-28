package org.koitharu.kotatsu.reader.ui

import kotlin.math.floor
import kotlin.math.pow

/**
 * Frame-rate-independent motion model for automatic scrolling.
 *
 * The stored preference remains normalized (0..1) for backwards compatibility,
 * while actual motion is expressed in density-independent pixels per second.
 */
internal class AutoScrollMotion {

	private var fractionalPixels = 0.0
	private var speedFactor = 0f

	fun nextDistance(frameSeconds: Float, paused: Boolean, pixelsPerSecond: Float): Int {
		val boundedFrameSeconds = frameSeconds.coerceIn(0f, MAX_FRAME_SECONDS)
		val target = if (paused) 0f else 1f
		val factorDelta = boundedFrameSeconds / RAMP_SECONDS
		speedFactor = if (target > speedFactor) {
			(speedFactor + factorDelta).coerceAtMost(target)
		} else {
			(speedFactor - factorDelta).coerceAtLeast(target)
		}
		fractionalPixels += pixelsPerSecond * speedFactor * boundedFrameSeconds
		val distance = floor(fractionalPixels).toInt()
		fractionalPixels -= distance
		return distance
	}

	fun reset() {
		fractionalPixels = 0.0
		speedFactor = 0f
	}

	companion object {
		private const val MIN_SPEED_DP_PER_SECOND = 24f
		private const val MAX_SPEED_DP_PER_SECOND = 1_800f
		private const val MIN_PAGE_DWELL_MS = 1_500L
		private const val MAX_PAGE_DWELL_MS = 45_000L
		private const val RAMP_SECONDS = 0.35f
		private const val MAX_FRAME_SECONDS = 0.1f

		fun speedDpPerSecond(preference: Float): Float {
			val normalized = preference.coerceIn(0f, 1f)
			return MIN_SPEED_DP_PER_SECOND *
				(MAX_SPEED_DP_PER_SECOND / MIN_SPEED_DP_PER_SECOND).pow(normalized)
		}

		fun pageDwellMillis(preference: Float): Long {
			val normalized = preference.coerceIn(0f, 1f)
			return (MAX_PAGE_DWELL_MS *
				(MIN_PAGE_DWELL_MS.toFloat() / MAX_PAGE_DWELL_MS).pow(normalized)).toLong()
		}
	}
}
