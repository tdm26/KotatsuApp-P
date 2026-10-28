package org.koitharu.kotatsu.sourcehealth.domain

import javax.inject.Inject

class SourceHealthTtlPolicy @Inject constructor() {

	fun expiresAt(status: SourceHealthStatus, now: Long, retryAfterAt: Long? = null): Long = when (status) {
		SourceHealthStatus.WORKING -> now + DAY
		SourceHealthStatus.NEEDS_VERIFICATION,
		SourceHealthStatus.NEEDS_LOGIN -> now + HALF_DAY
		SourceHealthStatus.RATE_LIMITED -> retryAfterAt?.coerceAtLeast(now + MINUTE) ?: now + HOUR
		SourceHealthStatus.TEMPORARY_FAILURE,
		SourceHealthStatus.RECHECK_PENDING -> now + HALF_HOUR
		SourceHealthStatus.REGION_OR_NETWORK_RESTRICTED -> now + HALF_DAY
		SourceHealthStatus.PARSER_BROKEN -> now + DAY
		SourceHealthStatus.CONFIRMED_UNAVAILABLE -> now + WEEK
		SourceHealthStatus.FIXING -> now + TEN_MINUTES
		SourceHealthStatus.UNKNOWN,
		SourceHealthStatus.STALE -> now + HOUR
	}

	private companion object {
		const val MINUTE = 60_000L
		const val TEN_MINUTES = 10L * MINUTE
		const val HALF_HOUR = 30L * MINUTE
		const val HOUR = 60L * MINUTE
		const val HALF_DAY = 12L * HOUR
		const val DAY = 24L * HOUR
		const val WEEK = 7L * DAY
	}
}
