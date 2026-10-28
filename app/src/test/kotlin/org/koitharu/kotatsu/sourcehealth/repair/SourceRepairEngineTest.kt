package org.koitharu.kotatsu.sourcehealth.repair

import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthErrorCategory
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthRecord
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthStatus
import org.koitharu.kotatsu.sourcehealth.probe.SourceProbeDepth
import org.koitharu.kotatsu.sourcehealth.probe.SourceProber

class SourceRepairEngineTest {

	@Test
	fun `transient retry requires meaningful validation`() = runTest {
		val ledger = FakeLedger(
			SourceHealthRecord(
				sourceId = "TEST",
				status = SourceHealthStatus.TEMPORARY_FAILURE,
				errorCategory = SourceHealthErrorCategory.TIMEOUT,
			),
		)
		val prober = FakeProber(SourceHealthRecord(sourceId = "TEST", status = SourceHealthStatus.WORKING))
		val engine = SourceRepairEngine(
			registry = SourceRepairRegistry(BoundedRetryRepairRecipe()),
			ledger = ledger,
			prober = prober,
		)

		val result = engine.repair("TEST")

		assertTrue(result is SourceRepairResult.Fixed)
		assertEquals(SourceProbeDepth.CATALOG_AND_DETAILS, prober.lastDepth)
		assertEquals(SourceRepairAttemptOutcome.SUCCEEDED, ledger.completedOutcome)
	}

	@Test
	fun `failed meaningful validation rolls back mutation`() = runTest {
		var mutated = false
		val recipe = object : SourceRepairRecipe {
			override val metadata = metadata(mutatesState = true)

			override fun supports(context: SourceRepairContext) = true

			override suspend fun apply(context: SourceRepairContext): SourceRepairUndo {
				mutated = true
				return object : SourceRepairUndo {
					override suspend fun rollback(): String {
						mutated = false
						return "mutation reverted"
					}
				}
			}
		}
		val original = SourceHealthRecord(
			sourceId = "TEST",
			status = SourceHealthStatus.PARSER_BROKEN,
			errorCategory = SourceHealthErrorCategory.PARSER_CHANGED,
		)
		val ledger = FakeLedger(original)
		val engine = SourceRepairEngine(
			registry = SourceRepairRegistry(recipe),
			ledger = ledger,
			prober = FakeProber(
				SourceHealthRecord(sourceId = "TEST", status = SourceHealthStatus.TEMPORARY_FAILURE),
			),
		)

		val result = engine.repair("TEST")

		assertTrue(result is SourceRepairResult.NotFixed)
		assertFalse(mutated)
		assertEquals(SourceRepairAttemptOutcome.ROLLED_BACK, ledger.completedOutcome)
		assertEquals(SourceHealthStatus.PARSER_BROKEN, ledger.health.status)
	}

	@Test
	fun `rollback failure requires manual recheck`() = runTest {
		val recipe = object : SourceRepairRecipe {
			override val metadata = metadata(mutatesState = true)
			override fun supports(context: SourceRepairContext) = true
			override suspend fun apply(context: SourceRepairContext) = object : SourceRepairUndo {
				override suspend fun rollback(): String = error("cannot restore")
			}
		}
		val ledger = FakeLedger(
			SourceHealthRecord(sourceId = "TEST", status = SourceHealthStatus.PARSER_BROKEN),
		)
		val engine = SourceRepairEngine(
			SourceRepairRegistry(recipe),
			ledger,
			FakeProber(SourceHealthRecord(sourceId = "TEST", status = SourceHealthStatus.PARSER_BROKEN)),
		)

		val result = engine.repair("TEST")

		assertTrue(result is SourceRepairResult.NotFixed)
		assertEquals(SourceHealthStatus.RECHECK_PENDING, ledger.health.status)
	}

	private fun metadata(mutatesState: Boolean) = SourceRepairRecipeMetadata(
		id = "test-repair",
		version = 1,
		failureSignature = setOf(SourceHealthErrorCategory.PARSER_CHANGED),
		exactOperations = listOf("mutate test state"),
		cooldownMs = 1_000,
		validationAction = "probe",
		revertAction = "restore",
		regressionTestId = "SourceRepairEngineTest",
		mutatesState = mutatesState,
	)

	private class FakeProber(private val result: SourceHealthRecord) : SourceProber {
		var lastDepth: SourceProbeDepth? = null
		override fun domainKey(sourceId: String) = "test.example"
		override suspend fun probe(sourceId: String, depth: SourceProbeDepth): SourceHealthRecord {
			lastDepth = depth
			return result
		}
	}

	private class FakeLedger(initialHealth: SourceHealthRecord) : SourceRepairLedger {
		var health = initialHealth
		var completedOutcome: SourceRepairAttemptOutcome? = null
		private val history = MutableStateFlow(emptyList<SourceRepairHistory>())

		override suspend fun getHealth(sourceId: String, now: Long) = health

		override suspend fun begin(
			health: SourceHealthRecord,
			recipe: SourceRepairRecipeMetadata,
			now: Long,
		): SourceRepairBeginResult = SourceRepairBeginResult.Started(
			SourceRepairAttempt(1, health.sourceId, recipe, health, now),
		)

		override suspend fun completeSuccess(
			attempt: SourceRepairAttempt,
			validatedHealth: SourceHealthRecord,
			now: Long,
		): SourceHealthRecord {
			completedOutcome = SourceRepairAttemptOutcome.SUCCEEDED
			health = validatedHealth
			return health
		}

		override suspend fun completeFailure(
			attempt: SourceRepairAttempt,
			outcome: SourceRepairAttemptOutcome,
			validationHealth: SourceHealthRecord?,
			summary: String,
			rollbackSummary: String,
			rollbackSucceeded: Boolean,
			now: Long,
		): SourceHealthRecord {
			completedOutcome = outcome
			health = attempt.previousHealth.copy(
				status = if (rollbackSucceeded) attempt.previousHealth.status else SourceHealthStatus.RECHECK_PENDING,
			)
			return health
		}

		override fun observeHistory(sourceId: String): Flow<List<SourceRepairHistory>> = history
	}
}
