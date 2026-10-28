package org.koitharu.kotatsu.sourcehealth.domain

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SourceHealthEvaluatorTest {

	private val evaluator = SourceHealthEvaluator(SourceHealthTtlPolicy())

	@Test
	fun `meaningful parser success marks working and resets failures`() {
		val previous = record(
			status = SourceHealthStatus.TEMPORARY_FAILURE,
			firstFailureAt = NOW - HOUR,
			lastFailureAt = NOW - HOUR,
			consecutiveFailures = 2,
		)
		val result = evaluator.evaluate(
			previous,
			evidence(SourceProbeOutcome.MEANINGFUL_SUCCESS, observedDomain = "example.org"),
			NOW,
		)

		assertEquals(SourceHealthStatus.WORKING, result.status)
		assertEquals(NOW, result.lastMeaningfulSuccessAt)
		assertEquals("example.org", result.lastKnownGoodDomain)
		assertEquals(0, result.consecutiveFailures)
		assertNull(result.firstFailureAt)
		assertNull(result.errorCategory)
	}

	@Test
	fun `challenge requires verification but is never unavailable`() {
		val result = evaluator.evaluate(
			null,
			evidence(
				outcome = SourceProbeOutcome.NEEDS_VERIFICATION,
				errorCategory = SourceHealthErrorCategory.CLOUDFLARE,
			),
			NOW,
		)

		assertEquals(SourceHealthStatus.NEEDS_VERIFICATION, result.status)
		assertTrue(result.verificationRequired)
		assertEquals(SourceHealthConfidence.HIGH, result.confidence)
	}

	@Test
	fun `login requirement remains distinct from unavailable`() {
		val result = evaluator.evaluate(null, evidence(SourceProbeOutcome.NEEDS_LOGIN), NOW)

		assertEquals(SourceHealthStatus.NEEDS_LOGIN, result.status)
		assertEquals(SourceHealthErrorCategory.AUTHENTICATION, result.errorCategory)
	}

	@Test
	fun `rate limit honors retry after`() {
		val retryAt = NOW + HOUR
		val result = evaluator.evaluate(
			null,
			evidence(SourceProbeOutcome.RATE_LIMITED, retryAfterAt = retryAt),
			NOW,
		)

		assertEquals(SourceHealthStatus.RATE_LIMITED, result.status)
		assertEquals(retryAt, result.retryAfterAt)
		assertEquals(retryAt, result.expiresAt)
	}

	@Test
	fun `device offline does not count as source failure`() {
		val previous = record(consecutiveFailures = 2, firstFailureAt = NOW - HOUR)
		val result = evaluator.evaluate(previous, evidence(SourceProbeOutcome.DEVICE_OFFLINE), NOW)

		assertEquals(SourceHealthStatus.UNKNOWN, result.status)
		assertEquals(SourceHealthErrorCategory.DEVICE_OFFLINE, result.errorCategory)
		assertEquals(2, result.consecutiveFailures)
		assertEquals(previous.firstFailureAt, result.firstFailureAt)
	}

	@Test
	fun `reachable site with parser failure is parser broken`() {
		val result = evaluator.evaluate(null, evidence(SourceProbeOutcome.PARSER_FAILURE), NOW)

		assertEquals(SourceHealthStatus.PARSER_BROKEN, result.status)
		assertEquals(SourceHealthErrorCategory.PARSER_CHANGED, result.errorCategory)
	}

	@Test
	fun `empty search result does not turn working source into failure`() {
		val previous = record(
			status = SourceHealthStatus.WORKING,
			lastMeaningfulSuccessAt = NOW - HOUR,
			checkedAt = NOW - HOUR,
			expiresAt = NOW + HOUR,
		)
		val result = evaluator.evaluate(previous, evidence(SourceProbeOutcome.EMPTY_RESULT), NOW)

		assertEquals(SourceHealthStatus.WORKING, result.status)
		assertEquals(0, result.consecutiveFailures)
		assertEquals(previous.lastMeaningfulSuccessAt, result.lastMeaningfulSuccessAt)
	}

	@Test
	fun `single permanent-looking failure is only temporary`() {
		val result = evaluator.evaluate(
			null,
			evidence(
				outcome = SourceProbeOutcome.PERMANENTLY_UNAVAILABLE,
				independentConfirmation = true,
			),
			NOW,
		)

		assertEquals(SourceHealthStatus.TEMPORARY_FAILURE, result.status)
		assertEquals(SourceHealthConfidence.LOW, result.confidence)
	}

	@Test
	fun `confirmed unavailable requires repeated separated independent evidence`() {
		val previous = record(
			status = SourceHealthStatus.TEMPORARY_FAILURE,
			firstFailureAt = NOW - DAY,
			lastFailureAt = NOW - HOUR,
			consecutiveFailures = 2,
		)
		val result = evaluator.evaluate(
			previous,
			evidence(
				outcome = SourceProbeOutcome.PERMANENTLY_UNAVAILABLE,
				independentConfirmation = true,
			),
			NOW,
		)

		assertEquals(SourceHealthStatus.CONFIRMED_UNAVAILABLE, result.status)
		assertEquals(SourceHealthConfidence.CONFIRMED, result.confidence)
		assertEquals(3, result.consecutiveFailures)
	}

	@Test
	fun `meaningful success restores previously unavailable source`() {
		val previous = record(
			status = SourceHealthStatus.CONFIRMED_UNAVAILABLE,
			firstFailureAt = NOW - DAY,
			lastFailureAt = NOW - HOUR,
			consecutiveFailures = 4,
		)
		val result = evaluator.evaluate(previous, evidence(SourceProbeOutcome.MEANINGFUL_SUCCESS), NOW)

		assertEquals(SourceHealthStatus.WORKING, result.status)
		assertEquals(0, result.consecutiveFailures)
	}

	@Test
	fun `probe never erases explicit user override`() {
		val previous = record(userOverride = SourceHealthStatus.WORKING, userOverrideAt = NOW - HOUR)
		val result = evaluator.evaluate(previous, evidence(SourceProbeOutcome.PARSER_FAILURE), NOW)

		assertEquals(SourceHealthStatus.PARSER_BROKEN, result.status)
		assertEquals(SourceHealthStatus.WORKING, result.effectiveStatus)
		assertEquals(previous.userOverrideAt, result.userOverrideAt)
	}

	private fun evidence(
		outcome: SourceProbeOutcome,
		observedDomain: String? = null,
		errorCategory: SourceHealthErrorCategory? = null,
		retryAfterAt: Long? = null,
		independentConfirmation: Boolean = false,
	) = SourceProbeEvidence(
		sourceId = SOURCE,
		operation = SourceOperation.CATALOG,
		outcome = outcome,
		observedDomain = observedDomain,
		errorCategory = errorCategory,
		retryAfterAt = retryAfterAt,
		independentConfirmation = independentConfirmation,
	)

	private fun record(
		status: SourceHealthStatus = SourceHealthStatus.UNKNOWN,
		lastMeaningfulSuccessAt: Long? = null,
		firstFailureAt: Long? = null,
		lastFailureAt: Long? = null,
		consecutiveFailures: Int = 0,
		userOverride: SourceHealthStatus? = null,
		userOverrideAt: Long? = null,
		checkedAt: Long = 0,
		expiresAt: Long = 0,
	) = SourceHealthRecord(
		sourceId = SOURCE,
		status = status,
		lastMeaningfulSuccessAt = lastMeaningfulSuccessAt,
		firstFailureAt = firstFailureAt,
		lastFailureAt = lastFailureAt,
		consecutiveFailures = consecutiveFailures,
		userOverride = userOverride,
		userOverrideAt = userOverrideAt,
		checkedAt = checkedAt,
		expiresAt = expiresAt,
	)

	private companion object {
		const val SOURCE = "TEST_SOURCE"
		const val NOW = 2_000_000_000_000L
		const val HOUR = 60L * 60L * 1000L
		const val DAY = 24L * HOUR
	}
}
