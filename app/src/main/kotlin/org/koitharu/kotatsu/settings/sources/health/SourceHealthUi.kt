package org.koitharu.kotatsu.settings.sources.health

import androidx.annotation.StringRes
import org.koitharu.kotatsu.R
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthStatus

@StringRes
fun SourceHealthStatus.titleResId(): Int = when (this) {
	SourceHealthStatus.WORKING -> R.string.source_health_working
	SourceHealthStatus.NEEDS_VERIFICATION -> R.string.source_health_needs_verification
	SourceHealthStatus.NEEDS_LOGIN -> R.string.source_health_needs_login
	SourceHealthStatus.RATE_LIMITED -> R.string.source_health_rate_limited
	SourceHealthStatus.TEMPORARY_FAILURE -> R.string.source_health_temporary_failure
	SourceHealthStatus.REGION_OR_NETWORK_RESTRICTED -> R.string.source_health_region_restricted
	SourceHealthStatus.PARSER_BROKEN -> R.string.source_health_needs_repair
	SourceHealthStatus.FIXING -> R.string.source_health_fixing
	SourceHealthStatus.RECHECK_PENDING -> R.string.source_health_recheck_pending
	SourceHealthStatus.CONFIRMED_UNAVAILABLE -> R.string.source_health_confirmed_unavailable
	SourceHealthStatus.UNKNOWN -> R.string.source_health_unknown
	SourceHealthStatus.STALE -> R.string.source_health_stale
}

fun SourceHealthStatus.sortPriority(): Int = when (this) {
	SourceHealthStatus.PARSER_BROKEN,
	SourceHealthStatus.FIXING,
	SourceHealthStatus.RECHECK_PENDING -> 0
	SourceHealthStatus.NEEDS_VERIFICATION,
	SourceHealthStatus.NEEDS_LOGIN -> 1
	SourceHealthStatus.TEMPORARY_FAILURE,
	SourceHealthStatus.RATE_LIMITED,
	SourceHealthStatus.REGION_OR_NETWORK_RESTRICTED -> 2
	SourceHealthStatus.CONFIRMED_UNAVAILABLE -> 3
	SourceHealthStatus.UNKNOWN,
	SourceHealthStatus.STALE -> 4
	SourceHealthStatus.WORKING -> 5
}
