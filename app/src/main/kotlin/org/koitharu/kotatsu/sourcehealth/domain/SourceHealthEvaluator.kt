package org.koitharu.kotatsu.sourcehealth.domain

import javax.inject.Inject

class SourceHealthEvaluator @Inject constructor(
	private val ttlPolicy: SourceHealthTtlPolicy,
) {

	fun evaluate(previous: SourceHealthRecord?, evidence: SourceProbeEvidence, now: Long): SourceHealthRecord {
		require(evidence.sourceId.isNotBlank()) { "Source ID is blank" }
		require(previous == null || previous.sourceId == evidence.sourceId) { "Source ID mismatch" }

		return when (evidence.outcome) {
			SourceProbeOutcome.MEANINGFUL_SUCCESS -> success(previous, evidence, now)
			SourceProbeOutcome.EMPTY_RESULT -> inconclusive(previous, evidence, now)
			SourceProbeOutcome.DEVICE_OFFLINE -> failure(
				previous = previous,
				evidence = evidence,
				now = now,
				status = SourceHealthStatus.UNKNOWN,
				category = SourceHealthErrorCategory.DEVICE_OFFLINE,
				confidence = SourceHealthConfidence.HIGH,
				countAsSourceFailure = false,
			)
			SourceProbeOutcome.NEEDS_VERIFICATION -> failure(
				previous, evidence, now, SourceHealthStatus.NEEDS_VERIFICATION,
				evidence.errorCategory ?: SourceHealthErrorCategory.CLOUDFLARE,
				SourceHealthConfidence.HIGH,
				verificationRequired = true,
			)
			SourceProbeOutcome.NEEDS_LOGIN -> failure(
				previous, evidence, now, SourceHealthStatus.NEEDS_LOGIN,
				SourceHealthErrorCategory.AUTHENTICATION, SourceHealthConfidence.HIGH,
			)
			SourceProbeOutcome.RATE_LIMITED -> failure(
				previous, evidence, now, SourceHealthStatus.RATE_LIMITED,
				SourceHealthErrorCategory.RATE_LIMIT, SourceHealthConfidence.HIGH,
			)
			SourceProbeOutcome.TRANSIENT_NETWORK_FAILURE -> failure(
				previous, evidence, now, SourceHealthStatus.TEMPORARY_FAILURE,
				evidence.errorCategory ?: SourceHealthErrorCategory.UNKNOWN,
				SourceHealthConfidence.MEDIUM,
			)
			SourceProbeOutcome.SERVER_FAILURE -> failure(
				previous, evidence, now, SourceHealthStatus.TEMPORARY_FAILURE,
				SourceHealthErrorCategory.HTTP_SERVER, SourceHealthConfidence.HIGH,
			)
			SourceProbeOutcome.REGION_OR_NETWORK_RESTRICTED -> failure(
				previous, evidence, now, SourceHealthStatus.REGION_OR_NETWORK_RESTRICTED,
				SourceHealthErrorCategory.REGION_BLOCK, SourceHealthConfidence.MEDIUM,
			)
			SourceProbeOutcome.PARSER_FAILURE -> failure(
				previous, evidence, now, SourceHealthStatus.PARSER_BROKEN,
				evidence.errorCategory ?: SourceHealthErrorCategory.PARSER_CHANGED,
				SourceHealthConfidence.HIGH,
			)
			SourceProbeOutcome.DOMAIN_MOVED -> failure(
				previous, evidence, now, SourceHealthStatus.RECHECK_PENDING,
				SourceHealthErrorCategory.DOMAIN_MOVED, SourceHealthConfidence.MEDIUM,
			)
			SourceProbeOutcome.PERMANENTLY_UNAVAILABLE -> permanentFailure(previous, evidence, now)
			SourceProbeOutcome.UNKNOWN_FAILURE -> failure(
				previous, evidence, now, SourceHealthStatus.UNKNOWN,
				evidence.errorCategory ?: SourceHealthErrorCategory.UNKNOWN,
				SourceHealthConfidence.LOW,
			)
		}
	}

	private fun success(
		previous: SourceHealthRecord?,
		evidence: SourceProbeEvidence,
		now: Long,
	): SourceHealthRecord = base(previous, evidence, now).copy(
		lastKnownGoodDomain = evidence.observedDomain ?: evidence.configuredDomain ?: previous?.lastKnownGoodDomain,
		status = SourceHealthStatus.WORKING,
		errorCategory = null,
		verificationRequired = false,
		lastMeaningfulSuccessAt = now,
		firstFailureAt = null,
		lastFailureAt = null,
		consecutiveFailures = 0,
		retryAfterAt = null,
		rootCause = null,
		confidence = SourceHealthConfidence.HIGH,
		expiresAt = ttlPolicy.expiresAt(SourceHealthStatus.WORKING, now),
	)

	private fun inconclusive(
		previous: SourceHealthRecord?,
		evidence: SourceProbeEvidence,
		now: Long,
	): SourceHealthRecord {
		val status = previous?.status?.takeIf { it == SourceHealthStatus.WORKING && previous.isFresh(now) }
			?: SourceHealthStatus.UNKNOWN
		return base(previous, evidence, now).copy(
			status = status,
			errorCategory = SourceHealthErrorCategory.PARSER_EMPTY,
			verificationRequired = false,
			confidence = SourceHealthConfidence.LOW,
			expiresAt = ttlPolicy.expiresAt(SourceHealthStatus.UNKNOWN, now),
		)
	}

	private fun permanentFailure(
		previous: SourceHealthRecord?,
		evidence: SourceProbeEvidence,
		now: Long,
	): SourceHealthRecord {
		val firstFailureAt = previous?.firstFailureAt ?: now
		val failures = (previous?.consecutiveFailures ?: 0) + 1
		val hasSeparatedEvidence = now - firstFailureAt >= CONFIRMATION_WINDOW
		val confirmed = evidence.removedAtOwnerRequest || (
			failures >= MIN_CONFIRMATION_FAILURES &&
				hasSeparatedEvidence &&
				evidence.independentConfirmation
			)
		return failure(
			previous = previous,
			evidence = evidence,
			now = now,
			status = if (confirmed) SourceHealthStatus.CONFIRMED_UNAVAILABLE else SourceHealthStatus.TEMPORARY_FAILURE,
			category = evidence.errorCategory ?: SourceHealthErrorCategory.UNKNOWN,
			confidence = if (confirmed) SourceHealthConfidence.CONFIRMED else SourceHealthConfidence.LOW,
		)
	}

	private fun failure(
		previous: SourceHealthRecord?,
		evidence: SourceProbeEvidence,
		now: Long,
		status: SourceHealthStatus,
		category: SourceHealthErrorCategory,
		confidence: SourceHealthConfidence,
		verificationRequired: Boolean = false,
		countAsSourceFailure: Boolean = true,
	): SourceHealthRecord {
		val failures = if (countAsSourceFailure) (previous?.consecutiveFailures ?: 0) + 1 else previous?.consecutiveFailures ?: 0
		return base(previous, evidence, now).copy(
			status = status,
			errorCategory = category,
			verificationRequired = verificationRequired,
			firstFailureAt = if (countAsSourceFailure) previous?.firstFailureAt ?: now else previous?.firstFailureAt,
			lastFailureAt = if (countAsSourceFailure) now else previous?.lastFailureAt,
			consecutiveFailures = failures,
			retryAfterAt = evidence.retryAfterAt,
			confidence = confidence,
			expiresAt = ttlPolicy.expiresAt(status, now, evidence.retryAfterAt),
		)
	}

	private fun base(
		previous: SourceHealthRecord?,
		evidence: SourceProbeEvidence,
		now: Long,
	): SourceHealthRecord = SourceHealthRecord(
		sourceId = evidence.sourceId,
		configuredDomain = evidence.configuredDomain ?: previous?.configuredDomain,
		lastKnownGoodDomain = previous?.lastKnownGoodDomain,
		lastMeaningfulSuccessAt = previous?.lastMeaningfulSuccessAt,
		firstFailureAt = previous?.firstFailureAt,
		lastFailureAt = previous?.lastFailureAt,
		consecutiveFailures = previous?.consecutiveFailures ?: 0,
		lastRemedyId = previous?.lastRemedyId,
		rootCause = evidence.rootCause ?: previous?.rootCause,
		evidenceSummary = evidence.summary,
		userOverride = previous?.userOverride,
		userOverrideAt = previous?.userOverrideAt,
		parserVersion = evidence.parserVersion ?: previous?.parserVersion,
		operation = evidence.operation,
		checkedAt = now,
	)

	private companion object {
		const val MIN_CONFIRMATION_FAILURES = 3
		const val CONFIRMATION_WINDOW = 24L * 60L * 60L * 1000L
	}
}
