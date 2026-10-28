package org.koitharu.kotatsu.sourcehealth.domain

import org.koitharu.kotatsu.parsers.model.MangaParserSource
import org.koitharu.kotatsu.parsers.model.MangaSource
import javax.inject.Inject

class SourceEligibilityPolicy @Inject constructor() {

	fun isEligibleForNormalDiscovery(
		source: MangaSource,
		record: SourceHealthRecord?,
		includeUnavailable: Boolean = false,
	): Boolean = when (source) {
		is MangaParserSource -> isEligibleForNormalDiscovery(record, source.isBroken, includeUnavailable)
		else -> true
	}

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
