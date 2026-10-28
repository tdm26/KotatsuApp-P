package org.koitharu.kotatsu.sourcehealth.domain

/**
 * Sources whose reading service has independently verifiable permanent closure evidence.
 *
 * This is deliberately narrower than parser `isBroken`: parked domains and owner/rights-holder
 * closure pages belong here, while captcha, login, timeouts, network failures, and parser changes do not.
 * A later meaningful parser success wins so a genuinely revived source can recover automatically.
 */
internal object KnownShutdownSources {

	private data class Entry(
		val domain: String,
		val reason: String,
	)

	private val entries = mapOf(
		"COMICK_FUN" to Entry("comick.io", "The official service no longer provides manga chapters"),
		"KAIJUNO8" to Entry("kaijuno8.fr", "The configured domain redirects to an unrelated site"),
		"MANGAAY" to Entry("manga-ay.com", "The configured domain is parked for sale"),
		"MANGASEE" to Entry("mangasee123.com", "The source closed in favor of Weeb Central"),
		"ONEPIECEEX" to Entry("onepieceex.net", "The configured domain redirects to an official closure page"),
		"VCOMYCS" to Entry("vivicomi8.info", "The configured domain is parked"),
	)
	val sourceIds: Set<String>
		get() = entries.keys

	fun contains(sourceId: String): Boolean = sourceId in entries

	fun recordOrNull(sourceId: String): SourceHealthRecord? = entries[sourceId]?.let { entry ->
		SourceHealthRecord(
			sourceId = sourceId,
			configuredDomain = entry.domain,
			status = SourceHealthStatus.CONFIRMED_UNAVAILABLE,
			rootCause = entry.reason,
			confidence = SourceHealthConfidence.CONFIRMED,
			evidenceSummary = "Confirmed site shutdown",
			expiresAt = Long.MAX_VALUE,
		)
	}

	fun applyTo(record: SourceHealthRecord): SourceHealthRecord {
		if (record.status == SourceHealthStatus.WORKING || record.userOverride != null) return record
		val known = recordOrNull(record.sourceId) ?: return record
		return record.copy(
			configuredDomain = record.configuredDomain ?: known.configuredDomain,
			status = SourceHealthStatus.CONFIRMED_UNAVAILABLE,
			rootCause = known.rootCause,
			confidence = SourceHealthConfidence.CONFIRMED,
			evidenceSummary = known.evidenceSummary,
			expiresAt = Long.MAX_VALUE,
		)
	}
}
