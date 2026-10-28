package org.koitharu.kotatsu.sourcehealth.repair

import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthErrorCategory
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthStatus
import javax.inject.Inject

class BoundedRetryRepairRecipe @Inject constructor() : SourceRepairRecipe {

	override val metadata = SourceRepairRecipeMetadata(
		id = "transient-bounded-retry",
		version = 1,
		failureSignature = setOf(
			SourceHealthErrorCategory.RATE_LIMIT,
			SourceHealthErrorCategory.DNS,
			SourceHealthErrorCategory.TIMEOUT,
			SourceHealthErrorCategory.TLS,
			SourceHealthErrorCategory.HTTP_SERVER,
		),
		exactOperations = listOf(
			"Honor the recorded retry-after timestamp",
			"Perform one bounded catalogue request using the normal parser session",
			"Validate one returned manga with the normal details parser",
		),
		maximumAttempts = 2,
		cooldownMs = 6L * 60L * 60L * 1000L,
		validationAction = "A catalogue and details probe must return meaningful parser data",
		revertAction = "No persistent source configuration is changed",
		regressionTestId = "SourceRepairEngineTest.transient retry requires meaningful validation",
		mutatesState = false,
	)

	override fun supports(context: SourceRepairContext): Boolean {
		val health = context.health
		return health.effectiveStatus in SUPPORTED_STATUSES &&
			health.errorCategory in metadata.failureSignature &&
			(health.retryAfterAt == null || health.retryAfterAt <= context.startedAt)
	}

	override suspend fun apply(context: SourceRepairContext): SourceRepairUndo = NoMutationUndo

	private data object NoMutationUndo : SourceRepairUndo {

		override suspend fun rollback(): String = "No source settings were changed"
	}

	private companion object {
		val SUPPORTED_STATUSES = setOf(
			SourceHealthStatus.TEMPORARY_FAILURE,
			SourceHealthStatus.RATE_LIMITED,
			SourceHealthStatus.RECHECK_PENDING,
		)
	}
}
