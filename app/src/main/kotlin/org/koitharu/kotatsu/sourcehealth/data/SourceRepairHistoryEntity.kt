package org.koitharu.kotatsu.sourcehealth.data

import androidx.room.ColumnInfo
import androidx.room.Entity
import androidx.room.Index
import androidx.room.PrimaryKey
import org.koitharu.kotatsu.core.db.TABLE_SOURCE_REPAIR_HISTORY
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthErrorCategory
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthStatus
import org.koitharu.kotatsu.sourcehealth.repair.SourceRepairAttemptOutcome
import org.koitharu.kotatsu.sourcehealth.repair.SourceRepairHistory

@Entity(
	tableName = TABLE_SOURCE_REPAIR_HISTORY,
	indices = [
		Index(value = ["source", "started_at"]),
		Index(value = ["source", "recipe_id", "recipe_version"]),
	],
)
data class SourceRepairHistoryEntity(
	@PrimaryKey(autoGenerate = true)
	@ColumnInfo(name = "id") val id: Long = 0,
	@ColumnInfo(name = "source") val sourceId: String,
	@ColumnInfo(name = "recipe_id") val recipeId: String,
	@ColumnInfo(name = "recipe_version") val recipeVersion: Int,
	@ColumnInfo(name = "outcome") val outcome: String,
	@ColumnInfo(name = "started_at") val startedAt: Long,
	@ColumnInfo(name = "completed_at") val completedAt: Long?,
	@ColumnInfo(name = "previous_status") val previousStatus: String,
	@ColumnInfo(name = "resulting_status") val resultingStatus: String?,
	@ColumnInfo(name = "failure_category") val failureCategory: String?,
	@ColumnInfo(name = "summary") val summary: String?,
	@ColumnInfo(name = "rollback_summary") val rollbackSummary: String?,
	@ColumnInfo(name = "regression_test_id") val regressionTestId: String,
)

internal fun SourceRepairHistoryEntity.toDomain() = SourceRepairHistory(
	id = id,
	sourceId = sourceId,
	recipeId = recipeId,
	recipeVersion = recipeVersion,
	outcome = enumValueOrDefault(outcome, SourceRepairAttemptOutcome.INTERRUPTED),
	startedAt = startedAt,
	completedAt = completedAt,
	previousStatus = enumValueOrDefault(previousStatus, SourceHealthStatus.UNKNOWN),
	resultingStatus = resultingStatus?.let { enumValueOrNull<SourceHealthStatus>(it) },
	failureCategory = failureCategory?.let { enumValueOrNull<SourceHealthErrorCategory>(it) },
	summary = summary,
	rollbackSummary = rollbackSummary,
	regressionTestId = regressionTestId,
)
