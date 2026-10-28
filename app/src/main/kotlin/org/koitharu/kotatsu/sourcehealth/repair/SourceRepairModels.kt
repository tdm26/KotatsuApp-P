package org.koitharu.kotatsu.sourcehealth.repair

import kotlinx.coroutines.flow.Flow
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthErrorCategory
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthRecord
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthStatus

data class SourceRepairRecipeMetadata(
	val id: String,
	val version: Int,
	val failureSignature: Set<SourceHealthErrorCategory>,
	val exactOperations: List<String>,
	val maximumAttempts: Int = 2,
	val cooldownMs: Long,
	val validationAction: String,
	val revertAction: String,
	val regressionTestId: String,
	val mutatesState: Boolean,
) {
	init {
		require(id.isNotBlank()) { "Recipe ID is blank" }
		require(version > 0) { "Recipe version must be positive" }
		require(maximumAttempts in 1..2) { "A repair recipe may make at most two attempts" }
		require(cooldownMs >= 0) { "Recipe cooldown is negative" }
		require(exactOperations.isNotEmpty()) { "Recipe operations are empty" }
		require(validationAction.isNotBlank()) { "Recipe validation is blank" }
		require(revertAction.isNotBlank()) { "Recipe revert action is blank" }
		require(regressionTestId.isNotBlank()) { "Recipe regression test ID is blank" }
	}

	val versionedId: String
		get() = "$id@$version"
}

data class SourceRepairContext(
	val health: SourceHealthRecord,
	val startedAt: Long,
)

interface SourceRepairUndo {

	suspend fun rollback(): String
}

interface SourceRepairRecipe {

	val metadata: SourceRepairRecipeMetadata

	fun supports(context: SourceRepairContext): Boolean

	suspend fun apply(context: SourceRepairContext): SourceRepairUndo
}

enum class SourceRepairAttemptOutcome {
	RUNNING,
	SUCCEEDED,
	NOT_FIXED,
	ROLLED_BACK,
	CANCELLED,
	INTERRUPTED,
}

data class SourceRepairHistory(
	val id: Long,
	val sourceId: String,
	val recipeId: String,
	val recipeVersion: Int,
	val outcome: SourceRepairAttemptOutcome,
	val startedAt: Long,
	val completedAt: Long?,
	val previousStatus: SourceHealthStatus,
	val resultingStatus: SourceHealthStatus?,
	val failureCategory: SourceHealthErrorCategory?,
	val summary: String?,
	val rollbackSummary: String?,
	val regressionTestId: String,
)

data class SourceRepairAttempt(
	val historyId: Long,
	val sourceId: String,
	val recipe: SourceRepairRecipeMetadata,
	val previousHealth: SourceHealthRecord,
	val startedAt: Long,
)

enum class SourceRepairRejection {
	NO_HEALTH_RECORD,
	NO_COMPATIBLE_RECIPE,
	ALREADY_HEALTHY,
	ALREADY_RUNNING,
	COOLDOWN_ACTIVE,
	ATTEMPTS_EXHAUSTED,
}

sealed interface SourceRepairBeginResult {

	data class Started(val attempt: SourceRepairAttempt) : SourceRepairBeginResult

	data class Rejected(val reason: SourceRepairRejection) : SourceRepairBeginResult
}

sealed interface SourceRepairResult {

	data class Fixed(
		val recipe: SourceRepairRecipeMetadata,
		val health: SourceHealthRecord,
	) : SourceRepairResult

	data class NotFixed(
		val recipe: SourceRepairRecipeMetadata,
		val health: SourceHealthRecord,
		val rollbackSummary: String,
	) : SourceRepairResult

	data class Failed(
		val recipe: SourceRepairRecipeMetadata,
		val health: SourceHealthRecord,
	) : SourceRepairResult

	data class Rejected(val reason: SourceRepairRejection) : SourceRepairResult
}

interface SourceRepairLedger {

	suspend fun getHealth(sourceId: String, now: Long): SourceHealthRecord?

	suspend fun begin(
		health: SourceHealthRecord,
		recipe: SourceRepairRecipeMetadata,
		now: Long,
	): SourceRepairBeginResult

	suspend fun completeSuccess(
		attempt: SourceRepairAttempt,
		validatedHealth: SourceHealthRecord,
		now: Long,
	): SourceHealthRecord

	suspend fun completeFailure(
		attempt: SourceRepairAttempt,
		outcome: SourceRepairAttemptOutcome,
		validationHealth: SourceHealthRecord?,
		summary: String,
		rollbackSummary: String,
		rollbackSucceeded: Boolean,
		now: Long,
	): SourceHealthRecord

	fun observeHistory(sourceId: String): Flow<List<SourceRepairHistory>>
}
