package org.koitharu.kotatsu.sourcehealth.data

import androidx.room.Dao
import androidx.room.Query
import androidx.room.Upsert
import kotlinx.coroutines.flow.Flow
import org.koitharu.kotatsu.core.db.TABLE_SOURCE_HEALTH

@Dao
interface SourceHealthDao {

	@Query("SELECT * FROM $TABLE_SOURCE_HEALTH WHERE source = :sourceId")
	suspend fun find(sourceId: String): SourceHealthEntity?

	@Query("SELECT * FROM $TABLE_SOURCE_HEALTH WHERE source = :sourceId")
	fun observe(sourceId: String): Flow<SourceHealthEntity?>

	@Query("SELECT * FROM $TABLE_SOURCE_HEALTH ORDER BY source")
	fun observeAll(): Flow<List<SourceHealthEntity>>

	@Query("SELECT * FROM $TABLE_SOURCE_HEALTH ORDER BY source")
	suspend fun findAll(): List<SourceHealthEntity>

	@Query("SELECT * FROM $TABLE_SOURCE_HEALTH WHERE expires_at <= :now ORDER BY expires_at LIMIT :limit")
	suspend fun findExpired(now: Long, limit: Int): List<SourceHealthEntity>

	@Upsert
	suspend fun upsert(entity: SourceHealthEntity)
}
