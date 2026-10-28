package org.koitharu.kotatsu.sourcehealth.repair

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthErrorCategory
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthStatus

class SourceRepairAttemptPolicyTest {

	private val policy = SourceRepairAttemptPolicy()
	private val recipe = SourceRepairRecipeMetadata(
		id = "test",
		version = 1,
		failureSignature = setOf(SourceHealthErrorCategory.TIMEOUT),
		exactOperations = listOf("test"),
		maximumAttempts = 2,
		cooldownMs = 1_000,
		validationAction = "validate",
		revertAction = "revert",
		regressionTestId = "test-id",
		mutatesState = false,
	)

	@Test
	fun `cooldown prevents immediate repeat`() {
		val history = listOf(history(id = 1, completedAt = 2_000))

		assertEquals(SourceRepairRejection.COOLDOWN_ACTIVE, policy.rejection(history, recipe, 2_500))
		assertNull(policy.rejection(history, recipe, 3_000))
	}

	@Test
	fun `two attempts exhaust one recipe version`() {
		val history = listOf(history(1, 1_000), history(2, 3_000))

		assertEquals(SourceRepairRejection.ATTEMPTS_EXHAUSTED, policy.rejection(history, recipe, 10_000))
	}

	@Test
	fun `running repair prevents overlap`() {
		val history = listOf(history(1, null, SourceRepairAttemptOutcome.RUNNING))

		assertEquals(SourceRepairRejection.ALREADY_RUNNING, policy.rejection(history, recipe, 10_000))
	}

	private fun history(
		id: Long,
		completedAt: Long?,
		outcome: SourceRepairAttemptOutcome = SourceRepairAttemptOutcome.NOT_FIXED,
	) = SourceRepairHistory(
		id = id,
		sourceId = "TEST",
		recipeId = recipe.id,
		recipeVersion = recipe.version,
		outcome = outcome,
		startedAt = (completedAt ?: 1_000) - 100,
		completedAt = completedAt,
		previousStatus = SourceHealthStatus.TEMPORARY_FAILURE,
		resultingStatus = SourceHealthStatus.TEMPORARY_FAILURE,
		failureCategory = SourceHealthErrorCategory.TIMEOUT,
		summary = null,
		rollbackSummary = null,
		regressionTestId = recipe.regressionTestId,
	)
}
