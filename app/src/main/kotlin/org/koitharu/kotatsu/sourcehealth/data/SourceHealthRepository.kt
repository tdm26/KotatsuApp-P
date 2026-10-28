package org.koitharu.kotatsu.sourcehealth.data

import androidx.room.withTransaction
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map
import org.koitharu.kotatsu.core.db.MangaDatabase
import org.koitharu.kotatsu.sourcehealth.domain.KnownShutdownSources
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthEvaluator
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthRecord
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthStatus
import org.koitharu.kotatsu.sourcehealth.domain.SourceProbeEvidence
import javax.inject.Inject
import javax.inject.Singleton

@Singleton
class SourceHealthRepository @Inject constructor(
	private val database: MangaDatabase,
	private val evaluator: SourceHealthEvaluator,
	private val sanitizer: SourceDiagnosticSanitizer,
) {

	private val dao: SourceHealthDao
		get() = database.getSourceHealthDao()

	suspend fun get(sourceId: String): SourceHealthRecord? =
		dao.find(sourceId)?.toDomain()?.let(KnownShutdownSources::applyTo)
			?: KnownShutdownSources.recordOrNull(sourceId)

	suspend fun getAll(): List<SourceHealthRecord> = dao.findAll().map { KnownShutdownSources.applyTo(it.toDomain()) }

	fun observe(sourceId: String): Flow<SourceHealthRecord?> = dao.observe(sourceId).map {
		it?.toDomain()?.let(KnownShutdownSources::applyTo) ?: KnownShutdownSources.recordOrNull(sourceId)
	}

	fun observeAll(): Flow<List<SourceHealthRecord>> = dao.observeAll().map { list ->
		list.map { KnownShutdownSources.applyTo(it.toDomain()) }
	}

	suspend fun getExpired(now: Long, limit: Int): List<SourceHealthRecord> {
		require(limit in 1..MAX_BATCH_SIZE) { "Invalid batch size: $limit" }
		return dao.findExpired(now, limit)
			.map { KnownShutdownSources.applyTo(it.toDomain()) }
			.filterNot { it.effectiveStatus == SourceHealthStatus.CONFIRMED_UNAVAILABLE }
	}

	suspend fun record(evidence: SourceProbeEvidence, now: Long): SourceHealthRecord = database.withTransaction {
		val previous = dao.find(evidence.sourceId)?.toDomain()
		val sanitizedEvidence = evidence.copy(
			summary = sanitizer.sanitize(evidence.summary),
			rootCause = sanitizer.sanitize(evidence.rootCause),
		)
		val result = evaluator.evaluate(previous, sanitizedEvidence, now)
		dao.upsert(result.toEntity())
		KnownShutdownSources.applyTo(result)
	}

	suspend fun setUserOverride(sourceId: String, status: SourceHealthStatus?, now: Long): SourceHealthRecord =
		database.withTransaction {
			val current = dao.find(sourceId)?.toDomain() ?: SourceHealthRecord(
				sourceId = sourceId,
				checkedAt = now,
				expiresAt = now,
			)
			val result = current.copy(
				userOverride = status,
				userOverrideAt = status?.let { now },
			)
			dao.upsert(result.toEntity())
			KnownShutdownSources.applyTo(result)
		}

	private companion object {
		const val MAX_BATCH_SIZE = 100
	}
}
