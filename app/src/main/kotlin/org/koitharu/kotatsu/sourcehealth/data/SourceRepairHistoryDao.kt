package org.koitharu.kotatsu.sourcehealth.data

import androidx.room.Dao
import androidx.room.Insert
import androidx.room.Query
import kotlinx.coroutines.flow.Flow
import org.koitharu.kotatsu.core.db.TABLE_SOURCE_REPAIR_HISTORY

@Dao
interface SourceRepairHistoryDao {

	@Query("SELECT * FROM $TABLE_SOURCE_REPAIR_HISTORY WHERE source = :sourceId ORDER BY started_at DESC LIMIT :limit")
	suspend fun findRecent(sourceId: String, limit: Int): List<SourceRepairHistoryEntity>

	@Query("SELECT * FROM $TABLE_SOURCE_REPAIR_HISTORY WHERE source = :sourceId ORDER BY started_at DESC LIMIT :limit")
	fun observeRecent(sourceId: String, limit: Int): Flow<List<SourceRepairHistoryEntity>>

	@Insert
	suspend fun insert(entity: SourceRepairHistoryEntity): Long

	@Query(
		"""
		UPDATE source_repair_history SET
			outcome = :outcome,
			completed_at = :completedAt,
			resulting_status = :resultingStatus,
			failure_category = :failureCategory,
			summary = :summary,
			rollback_summary = :rollbackSummary
		WHERE id = :id
		""",
	)
	suspend fun complete(
		id: Long,
		outcome: String,
		completedAt: Long,
		resultingStatus: String?,
		failureCategory: String?,
		summary: String?,
		rollbackSummary: String?,
	)

	@Query(
		"""
		UPDATE source_repair_history SET
			outcome = 'INTERRUPTED',
			completed_at = :now,
			summary = 'Repair was interrupted before completion'
		WHERE source = :sourceId AND outcome = 'RUNNING' AND started_at <= :startedBefore
		""",
	)
	suspend fun interruptStaleRunning(sourceId: String, startedBefore: Long, now: Long)

	@Query(
		"""
		DELETE FROM source_repair_history
		WHERE source = :sourceId AND id IN (
			SELECT id FROM source_repair_history
			WHERE source = :sourceId
			ORDER BY started_at DESC
			LIMIT -1 OFFSET :keep
		)
		""",
	)
	suspend fun prune(sourceId: String, keep: Int)
}
