package org.koitharu.kotatsu.sourcehealth.data

import androidx.room.withTransaction
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map
import org.koitharu.kotatsu.core.db.MangaDatabase
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthRecord
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthStatus
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthTtlPolicy
import org.koitharu.kotatsu.sourcehealth.repair.SourceRepairAttempt
import org.koitharu.kotatsu.sourcehealth.repair.SourceRepairAttemptOutcome
import org.koitharu.kotatsu.sourcehealth.repair.SourceRepairAttemptPolicy
import org.koitharu.kotatsu.sourcehealth.repair.SourceRepairBeginResult
import org.koitharu.kotatsu.sourcehealth.repair.SourceRepairHistory
import org.koitharu.kotatsu.sourcehealth.repair.SourceRepairLedger
import org.koitharu.kotatsu.sourcehealth.repair.SourceRepairRecipeMetadata
import org.koitharu.kotatsu.sourcehealth.repair.SourceRepairRejection
import javax.inject.Inject
import javax.inject.Singleton

@Singleton
class SourceRepairRepository @Inject constructor(
	private val database: MangaDatabase,
	private val attemptPolicy: SourceRepairAttemptPolicy,
	private val ttlPolicy: SourceHealthTtlPolicy,
	private val sanitizer: SourceDiagnosticSanitizer,
) : SourceRepairLedger {

	private val healthDao: SourceHealthDao
		get() = database.getSourceHealthDao()

	private val historyDao: SourceRepairHistoryDao
		get() = database.getSourceRepairHistoryDao()

	override suspend fun getHealth(sourceId: String, now: Long): SourceHealthRecord? = database.withTransaction {
		historyDao.interruptStaleRunning(sourceId, now - STALE_ATTEMPT_MS, now)
		val current = healthDao.find(sourceId)?.toDomain() ?: return@withTransaction null
		if (current.status != SourceHealthStatus.FIXING || current.isFresh(now)) {
			return@withTransaction current
		}
		val recovered = current.copy(
			status = SourceHealthStatus.RECHECK_PENDING,
			checkedAt = now,
			expiresAt = ttlPolicy.expiresAt(SourceHealthStatus.RECHECK_PENDING, now),
			evidenceSummary = "Interrupted repair recovered; recheck required",
		)
		healthDao.upsert(recovered.toEntity())
		recovered
	}

	override suspend fun begin(
		health: SourceHealthRecord,
		recipe: SourceRepairRecipeMetadata,
		now: Long,
	): SourceRepairBeginResult = database.withTransaction {
		val current = healthDao.find(health.sourceId)?.toDomain() ?: health
		if (current.status == SourceHealthStatus.WORKING) {
			return@withTransaction SourceRepairBeginResult.Rejected(
				SourceRepairRejection.ALREADY_HEALTHY,
			)
		}
		val history = historyDao.findRecent(health.sourceId, HISTORY_LIMIT).map(SourceRepairHistoryEntity::toDomain)
		attemptPolicy.rejection(history, recipe, now)?.let {
			return@withTransaction SourceRepairBeginResult.Rejected(it)
		}
		val historyId = historyDao.insert(
			SourceRepairHistoryEntity(
				sourceId = current.sourceId,
				recipeId = recipe.id,
				recipeVersion = recipe.version,
				outcome = SourceRepairAttemptOutcome.RUNNING.name,
				startedAt = now,
				completedAt = null,
				previousStatus = current.status.name,
				resultingStatus = null,
				failureCategory = current.errorCategory?.name,
				summary = null,
				rollbackSummary = null,
				regressionTestId = recipe.regressionTestId,
			),
		)
		healthDao.upsert(
			current.copy(
				status = SourceHealthStatus.FIXING,
				lastRemedyId = recipe.versionedId,
				checkedAt = now,
				expiresAt = ttlPolicy.expiresAt(SourceHealthStatus.FIXING, now),
				evidenceSummary = "Applying ${recipe.versionedId}",
			).toEntity(),
		)
		SourceRepairBeginResult.Started(
			SourceRepairAttempt(historyId, current.sourceId, recipe, current, now),
		)
	}

	override suspend fun completeSuccess(
		attempt: SourceRepairAttempt,
		validatedHealth: SourceHealthRecord,
		now: Long,
	): SourceHealthRecord = database.withTransaction {
		val result = validatedHealth.copy(lastRemedyId = attempt.recipe.versionedId)
		healthDao.upsert(result.toEntity())
		historyDao.complete(
			id = attempt.historyId,
			outcome = SourceRepairAttemptOutcome.SUCCEEDED.name,
			completedAt = now,
			resultingStatus = result.status.name,
			failureCategory = result.errorCategory?.name,
			summary = sanitizer.sanitize("Meaningful catalogue and details validation succeeded"),
			rollbackSummary = null,
		)
		historyDao.prune(attempt.sourceId, HISTORY_LIMIT)
		result
	}

	override suspend fun completeFailure(
		attempt: SourceRepairAttempt,
		outcome: SourceRepairAttemptOutcome,
		validationHealth: SourceHealthRecord?,
		summary: String,
		rollbackSummary: String,
		rollbackSucceeded: Boolean,
		now: Long,
	): SourceHealthRecord = database.withTransaction {
		require(outcome != SourceRepairAttemptOutcome.RUNNING && outcome != SourceRepairAttemptOutcome.SUCCEEDED)
		val previous = attempt.previousHealth
		val restoredStatus = if (rollbackSucceeded) previous.status else SourceHealthStatus.RECHECK_PENDING
		val restored = previous.copy(
			status = restoredStatus,
			lastRemedyId = attempt.recipe.versionedId,
			checkedAt = now,
			expiresAt = ttlPolicy.expiresAt(restoredStatus, now, previous.retryAfterAt),
			evidenceSummary = sanitizer.sanitize(
				if (rollbackSucceeded) {
					"${attempt.recipe.versionedId} not fixed; previous state restored"
				} else {
					"${attempt.recipe.versionedId} rollback failed; manual recheck required"
				},
			),
		)
		healthDao.upsert(restored.toEntity())
		historyDao.complete(
			id = attempt.historyId,
			outcome = outcome.name,
			completedAt = now,
			resultingStatus = validationHealth?.status?.name ?: restored.status.name,
			failureCategory = validationHealth?.errorCategory?.name ?: restored.errorCategory?.name,
			summary = sanitizer.sanitize(summary),
			rollbackSummary = sanitizer.sanitize(rollbackSummary),
		)
		historyDao.prune(attempt.sourceId, HISTORY_LIMIT)
		restored
	}

	override fun observeHistory(sourceId: String): Flow<List<SourceRepairHistory>> =
		historyDao.observeRecent(sourceId, HISTORY_LIMIT).map { list -> list.map(SourceRepairHistoryEntity::toDomain) }

	private companion object {
		const val HISTORY_LIMIT = 20
		const val STALE_ATTEMPT_MS = 10L * 60L * 1000L
	}
}
