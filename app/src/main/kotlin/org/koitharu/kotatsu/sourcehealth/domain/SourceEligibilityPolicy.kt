package org.koitharu.kotatsu.sourcehealth.domain

import javax.inject.Inject

class SourceEligibilityPolicy @Inject constructor() {

	fun isEligibleForNormalDiscovery(
		record: SourceHealthRecord?,
		isStaticallyBroken: Boolean,
		includeUnavailable: Boolean = false,
	): Boolean {
		if (includeUnavailable) {
			return true
		}
		return when (record?.effectiveStatus) {
			SourceHealthStatus.CONFIRMED_UNAVAILABLE,
			SourceHealthStatus.PARSER_BROKEN,
			SourceHealthStatus.FIXING -> false
			SourceHealthStatus.WORKING -> true
			SourceHealthStatus.NEEDS_VERIFICATION,
			SourceHealthStatus.NEEDS_LOGIN,
			SourceHealthStatus.RATE_LIMITED,
			SourceHealthStatus.TEMPORARY_FAILURE,
			SourceHealthStatus.REGION_OR_NETWORK_RESTRICTED,
			SourceHealthStatus.RECHECK_PENDING -> !isStaticallyBroken
			SourceHealthStatus.UNKNOWN,
			SourceHealthStatus.STALE,
			null -> !isStaticallyBroken
		}
	}
}
