package org.koitharu.kotatsu.sourcehealth.domain

data class SourceHealthRecord(
	val sourceId: String,
	val configuredDomain: String? = null,
	val lastKnownGoodDomain: String? = null,
	val status: SourceHealthStatus = SourceHealthStatus.UNKNOWN,
	val errorCategory: SourceHealthErrorCategory? = null,
	val operation: SourceOperation? = null,
	val verificationRequired: Boolean = false,
	val lastMeaningfulSuccessAt: Long? = null,
	val firstFailureAt: Long? = null,
	val lastFailureAt: Long? = null,
	val consecutiveFailures: Int = 0,
	val retryAfterAt: Long? = null,
	val lastRemedyId: String? = null,
	val rootCause: String? = null,
	val confidence: SourceHealthConfidence = SourceHealthConfidence.NONE,
	val evidenceSummary: String? = null,
	val userOverride: SourceHealthStatus? = null,
	val userOverrideAt: Long? = null,
	val parserVersion: String? = null,
	val checkedAt: Long = 0,
	val expiresAt: Long = 0,
) {
	val effectiveStatus: SourceHealthStatus
		get() = userOverride ?: status

	fun isFresh(now: Long): Boolean = checkedAt > 0 && expiresAt > now
}

data class SourceProbeEvidence(
	val sourceId: String,
	val operation: SourceOperation,
	val outcome: SourceProbeOutcome,
	val configuredDomain: String? = null,
	val observedDomain: String? = null,
	val errorCategory: SourceHealthErrorCategory? = null,
	val retryAfterAt: Long? = null,
	val summary: String? = null,
	val rootCause: String? = null,
	val parserVersion: String? = null,
	val independentConfirmation: Boolean = false,
	val removedAtOwnerRequest: Boolean = false,
)
