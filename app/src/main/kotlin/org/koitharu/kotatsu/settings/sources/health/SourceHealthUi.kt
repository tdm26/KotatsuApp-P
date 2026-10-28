package org.koitharu.kotatsu.settings.sources.health

import androidx.annotation.StringRes
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import org.koitharu.kotatsu.R
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthStatus

enum class SourceHealthOperationPhase {
	SCANNING,
	AUTO_FIXING,
}

enum class SourceHealthFilter {
	WORKING,
	VERIFICATION,
	NEEDS_REPAIR,
	TEMPORARY,
	HIDDEN,
	NOT_CHECKED,
	;

	fun matches(status: SourceHealthStatus): Boolean = when (this) {
		WORKING -> status == SourceHealthStatus.WORKING
		VERIFICATION -> status == SourceHealthStatus.NEEDS_VERIFICATION || status == SourceHealthStatus.NEEDS_LOGIN
		NEEDS_REPAIR -> status == SourceHealthStatus.PARSER_BROKEN || status == SourceHealthStatus.FIXING ||
			status == SourceHealthStatus.RECHECK_PENDING
		TEMPORARY -> status == SourceHealthStatus.RATE_LIMITED || status == SourceHealthStatus.TEMPORARY_FAILURE ||
			status == SourceHealthStatus.REGION_OR_NETWORK_RESTRICTED
		HIDDEN -> status == SourceHealthStatus.CONFIRMED_UNAVAILABLE
		NOT_CHECKED -> status == SourceHealthStatus.UNKNOWN || status == SourceHealthStatus.STALE
	}
}

data class SourceHealthOperationProgress(
	val phase: SourceHealthOperationPhase,
	val completed: Int,
	val total: Int,
	val currentSourceId: String?,
)

internal class SourceHealthOperationState {

	private val mutableProgress = MutableStateFlow<SourceHealthOperationProgress?>(null)
	val progress: StateFlow<SourceHealthOperationProgress?> = mutableProgress.asStateFlow()

	fun update(progress: SourceHealthOperationProgress) {
		mutableProgress.value = progress
	}

	fun clear() {
		mutableProgress.value = null
	}
}

internal data class SourceAutoFixPlan<T>(
	val attempts: List<T>,
	val deferredCount: Int,
)

internal fun <T> planAutoFix(candidates: Collection<T>, enabled: Boolean): SourceAutoFixPlan<T> {
	if (!enabled) return SourceAutoFixPlan(emptyList(), 0)
	val attempts = candidates.take(MAX_AUTO_FIX_ATTEMPTS_PER_SCAN)
	return SourceAutoFixPlan(
		attempts = attempts,
		deferredCount = candidates.size - attempts.size,
	)
}

internal const val MAX_AUTO_FIX_ATTEMPTS_PER_SCAN = 20

@StringRes
fun SourceHealthStatus.titleResId(): Int = when (this) {
	SourceHealthStatus.WORKING -> R.string.source_health_working
	SourceHealthStatus.NEEDS_VERIFICATION -> R.string.source_health_needs_verification
	SourceHealthStatus.NEEDS_LOGIN -> R.string.source_health_needs_login
	SourceHealthStatus.RATE_LIMITED -> R.string.source_health_rate_limited
	SourceHealthStatus.TEMPORARY_FAILURE -> R.string.source_health_temporary_failure
	SourceHealthStatus.REGION_OR_NETWORK_RESTRICTED -> R.string.source_health_region_restricted
	SourceHealthStatus.PARSER_BROKEN -> R.string.source_health_needs_repair
	SourceHealthStatus.FIXING -> R.string.source_health_fixing
	SourceHealthStatus.RECHECK_PENDING -> R.string.source_health_recheck_pending
	SourceHealthStatus.CONFIRMED_UNAVAILABLE -> R.string.source_health_confirmed_unavailable
	SourceHealthStatus.UNKNOWN -> R.string.source_health_unknown
	SourceHealthStatus.STALE -> R.string.source_health_stale
}

fun SourceHealthStatus.sortPriority(): Int = when (this) {
	SourceHealthStatus.PARSER_BROKEN,
	SourceHealthStatus.FIXING,
	SourceHealthStatus.RECHECK_PENDING -> 0
	SourceHealthStatus.NEEDS_VERIFICATION,
	SourceHealthStatus.NEEDS_LOGIN -> 1
	SourceHealthStatus.TEMPORARY_FAILURE,
	SourceHealthStatus.RATE_LIMITED,
	SourceHealthStatus.REGION_OR_NETWORK_RESTRICTED -> 2
	SourceHealthStatus.CONFIRMED_UNAVAILABLE -> 3
	SourceHealthStatus.UNKNOWN,
	SourceHealthStatus.STALE -> 4
	SourceHealthStatus.WORKING -> 5
}
