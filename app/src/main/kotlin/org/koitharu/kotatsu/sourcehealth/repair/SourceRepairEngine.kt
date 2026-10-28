package org.koitharu.kotatsu.sourcehealth.repair

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthStatus
import org.koitharu.kotatsu.sourcehealth.probe.SourceProbeDepth
import org.koitharu.kotatsu.sourcehealth.probe.SourceProber
import javax.inject.Inject
import javax.inject.Singleton

@Singleton
class SourceRepairEngine @Inject constructor(
	private val registry: SourceRepairRegistry,
	private val ledger: SourceRepairLedger,
	private val prober: SourceProber,
) {

	suspend fun repair(sourceId: String, recipeId: String? = null): SourceRepairResult {
		val now = System.currentTimeMillis()
		val health = ledger.getHealth(sourceId, now)
			?: return SourceRepairResult.Rejected(SourceRepairRejection.NO_HEALTH_RECORD)
		if (health.status == SourceHealthStatus.WORKING) {
			return SourceRepairResult.Rejected(SourceRepairRejection.ALREADY_HEALTHY)
		}
		val context = SourceRepairContext(health, now)
		val recipe = if (recipeId == null) {
			registry.matching(context).firstOrNull()
		} else {
			registry.find(recipeId)?.takeIf { it.supports(context) }
		} ?: return SourceRepairResult.Rejected(SourceRepairRejection.NO_COMPATIBLE_RECIPE)

		val attempt = when (val result = ledger.begin(health, recipe.metadata, now)) {
			is SourceRepairBeginResult.Started -> result.attempt
			is SourceRepairBeginResult.Rejected -> return SourceRepairResult.Rejected(result.reason)
		}
		var undo: SourceRepairUndo? = null
		return try {
			undo = recipe.apply(SourceRepairContext(attempt.previousHealth, attempt.startedAt))
			val validation = prober.probe(sourceId, SourceProbeDepth.CATALOG_AND_DETAILS)
			if (validation.status == SourceHealthStatus.WORKING) {
				SourceRepairResult.Fixed(
					recipe = recipe.metadata,
					health = ledger.completeSuccess(attempt, validation, System.currentTimeMillis()),
				)
			} else {
				val rollback = rollbackSafely(undo)
				SourceRepairResult.NotFixed(
					recipe = recipe.metadata,
					health = ledger.completeFailure(
						attempt = attempt,
						outcome = if (recipe.metadata.mutatesState) {
							SourceRepairAttemptOutcome.ROLLED_BACK
						} else {
							SourceRepairAttemptOutcome.NOT_FIXED
						},
						validationHealth = validation,
						summary = "Validation did not produce meaningful parser data",
						rollbackSummary = rollback.summary,
						rollbackSucceeded = rollback.succeeded,
						now = System.currentTimeMillis(),
					),
					rollbackSummary = rollback.summary,
				)
			}
		} catch (e: CancellationException) {
			withContext(NonCancellable) {
				val rollback = rollbackSafely(undo)
				ledger.completeFailure(
					attempt = attempt,
					outcome = SourceRepairAttemptOutcome.CANCELLED,
					validationHealth = null,
					summary = "Repair cancelled",
					rollbackSummary = rollback.summary,
					rollbackSucceeded = rollback.succeeded,
					now = System.currentTimeMillis(),
				)
			}
			throw e
		} catch (e: Throwable) {
			val rollback = rollbackSafely(undo)
			SourceRepairResult.Failed(
				recipe = recipe.metadata,
				health = ledger.completeFailure(
					attempt = attempt,
					outcome = if (recipe.metadata.mutatesState && undo != null) {
						SourceRepairAttemptOutcome.ROLLED_BACK
					} else {
						SourceRepairAttemptOutcome.NOT_FIXED
					},
					validationHealth = null,
					summary = e.message ?: e::class.java.simpleName,
					rollbackSummary = rollback.summary,
					rollbackSucceeded = rollback.succeeded,
					now = System.currentTimeMillis(),
				),
			)
		}
	}

	private suspend fun rollbackSafely(undo: SourceRepairUndo?): RollbackResult {
		if (undo == null) {
			return RollbackResult(true, "Recipe stopped before persistent changes were applied")
		}
		return try {
			RollbackResult(true, undo.rollback())
		} catch (e: Throwable) {
			RollbackResult(false, "Rollback failed: ${e.message ?: e::class.java.simpleName}")
		}
	}

	private data class RollbackResult(val succeeded: Boolean, val summary: String)
}
