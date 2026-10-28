package org.koitharu.kotatsu.sourcehealth.repair

import javax.inject.Inject

class SourceRepairAttemptPolicy @Inject constructor() {

	fun rejection(
		history: List<SourceRepairHistory>,
		recipe: SourceRepairRecipeMetadata,
		now: Long,
	): SourceRepairRejection? {
		val matching = history.filter { it.recipeId == recipe.id && it.recipeVersion == recipe.version }
		if (matching.any { it.outcome == SourceRepairAttemptOutcome.RUNNING }) {
			return SourceRepairRejection.ALREADY_RUNNING
		}
		if (matching.size >= recipe.maximumAttempts) {
			return SourceRepairRejection.ATTEMPTS_EXHAUSTED
		}
		val latestCompletedAt = matching.maxOfOrNull { it.completedAt ?: it.startedAt }
		if (latestCompletedAt != null && latestCompletedAt + recipe.cooldownMs > now) {
			return SourceRepairRejection.COOLDOWN_ACTIVE
		}
		return null
	}
}
