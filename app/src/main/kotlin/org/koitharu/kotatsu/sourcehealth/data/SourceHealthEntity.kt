package org.koitharu.kotatsu.sourcehealth.data

import androidx.room.ColumnInfo
import androidx.room.Entity
import androidx.room.Index
import androidx.room.PrimaryKey
import org.koitharu.kotatsu.core.db.TABLE_SOURCE_HEALTH
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthConfidence
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthErrorCategory
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthRecord
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthStatus
import org.koitharu.kotatsu.sourcehealth.domain.SourceOperation

@Entity(
	tableName = TABLE_SOURCE_HEALTH,
	indices = [
		Index(value = ["status"]),
		Index(value = ["expires_at"]),
	],
)
data class SourceHealthEntity(
	@PrimaryKey(autoGenerate = false)
	@ColumnInfo(name = "source") val sourceId: String,
	@ColumnInfo(name = "configured_domain") val configuredDomain: String?,
	@ColumnInfo(name = "last_good_domain") val lastKnownGoodDomain: String?,
	@ColumnInfo(name = "status") val status: String,
	@ColumnInfo(name = "error_category") val errorCategory: String?,
	@ColumnInfo(name = "operation") val operation: String?,
	@ColumnInfo(name = "verification_required") val verificationRequired: Boolean,
	@ColumnInfo(name = "last_success_at") val lastMeaningfulSuccessAt: Long?,
	@ColumnInfo(name = "first_failure_at") val firstFailureAt: Long?,
	@ColumnInfo(name = "last_failure_at") val lastFailureAt: Long?,
	@ColumnInfo(name = "consecutive_failures") val consecutiveFailures: Int,
	@ColumnInfo(name = "retry_after_at") val retryAfterAt: Long?,
	@ColumnInfo(name = "last_remedy") val lastRemedyId: String?,
	@ColumnInfo(name = "root_cause") val rootCause: String?,
	@ColumnInfo(name = "confidence") val confidence: String,
	@ColumnInfo(name = "evidence_summary") val evidenceSummary: String?,
	@ColumnInfo(name = "user_override") val userOverride: String?,
	@ColumnInfo(name = "user_override_at") val userOverrideAt: Long?,
	@ColumnInfo(name = "parser_version") val parserVersion: String?,
	@ColumnInfo(name = "checked_at") val checkedAt: Long,
	@ColumnInfo(name = "expires_at") val expiresAt: Long,
)

internal fun SourceHealthEntity.toDomain() = SourceHealthRecord(
	sourceId = sourceId,
	configuredDomain = configuredDomain,
	lastKnownGoodDomain = lastKnownGoodDomain,
	status = enumValueOrDefault(status, SourceHealthStatus.UNKNOWN),
	errorCategory = errorCategory?.let { enumValueOrNull<SourceHealthErrorCategory>(it) },
	operation = operation?.let { enumValueOrNull<SourceOperation>(it) },
	verificationRequired = verificationRequired,
	lastMeaningfulSuccessAt = lastMeaningfulSuccessAt,
	firstFailureAt = firstFailureAt,
	lastFailureAt = lastFailureAt,
	consecutiveFailures = consecutiveFailures,
	retryAfterAt = retryAfterAt,
	lastRemedyId = lastRemedyId,
	rootCause = rootCause,
	confidence = enumValueOrDefault(confidence, SourceHealthConfidence.NONE),
	evidenceSummary = evidenceSummary,
	userOverride = userOverride?.let { enumValueOrNull<SourceHealthStatus>(it) },
	userOverrideAt = userOverrideAt,
	parserVersion = parserVersion,
	checkedAt = checkedAt,
	expiresAt = expiresAt,
)

internal fun SourceHealthRecord.toEntity() = SourceHealthEntity(
	sourceId = sourceId,
	configuredDomain = configuredDomain,
	lastKnownGoodDomain = lastKnownGoodDomain,
	status = status.name,
	errorCategory = errorCategory?.name,
	operation = operation?.name,
	verificationRequired = verificationRequired,
	lastMeaningfulSuccessAt = lastMeaningfulSuccessAt,
	firstFailureAt = firstFailureAt,
	lastFailureAt = lastFailureAt,
	consecutiveFailures = consecutiveFailures,
	retryAfterAt = retryAfterAt,
	lastRemedyId = lastRemedyId,
	rootCause = rootCause,
	confidence = confidence.name,
	evidenceSummary = evidenceSummary,
	userOverride = userOverride?.name,
	userOverrideAt = userOverrideAt,
	parserVersion = parserVersion,
	checkedAt = checkedAt,
	expiresAt = expiresAt,
)

internal inline fun <reified T : Enum<T>> enumValueOrNull(value: String): T? =
	enumValues<T>().firstOrNull { it.name == value }

internal inline fun <reified T : Enum<T>> enumValueOrDefault(value: String, default: T): T =
	enumValueOrNull<T>(value) ?: default
