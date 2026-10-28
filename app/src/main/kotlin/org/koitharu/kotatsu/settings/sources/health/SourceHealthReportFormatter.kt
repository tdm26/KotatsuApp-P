package org.koitharu.kotatsu.settings.sources.health

import org.koitharu.kotatsu.BuildConfig
import org.koitharu.kotatsu.sourcehealth.data.SourceDiagnosticSanitizer
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthRecord
import org.koitharu.kotatsu.sourcehealth.repair.SourceRepairHistory
import javax.inject.Inject

class SourceHealthReportFormatter @Inject constructor(
	private val sanitizer: SourceDiagnosticSanitizer,
) {

	fun format(health: SourceHealthRecord, history: List<SourceRepairHistory>): String = buildString {
		appendLine("Kotatsu source health diagnostic (redacted)")
		appendLine("App version: ${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})")
		appendLine("Source ID: ${health.sourceId}")
		appendLine("Status: ${health.status}")
		appendLine("Effective status: ${health.effectiveStatus}")
		appendLine("User override: ${health.userOverride ?: "automatic"}")
		appendLine("Operation: ${health.operation ?: "none"}")
		appendLine("Error category: ${health.errorCategory ?: "none"}")
		appendLine("Verification required: ${health.verificationRequired}")
		appendSanitized("Configured domain", health.configuredDomain)
		appendSanitized("Last known good domain", health.lastKnownGoodDomain)
		appendLine("Last meaningful success: ${health.lastMeaningfulSuccessAt ?: "never"}")
		appendLine("First failure: ${health.firstFailureAt ?: "none"}")
		appendLine("Last failure: ${health.lastFailureAt ?: "none"}")
		appendLine("Consecutive failures: ${health.consecutiveFailures}")
		appendLine("Retry after: ${health.retryAfterAt ?: "none"}")
		appendSanitized("Last remedy", health.lastRemedyId)
		appendSanitized("Root cause", health.rootCause)
		appendSanitized("Evidence", health.evidenceSummary)
		appendLine("Confidence: ${health.confidence}")
		appendSanitized("Parser version", health.parserVersion)
		appendLine("Checked at: ${health.checkedAt}")
		appendLine("Expires at: ${health.expiresAt}")
		appendLine("Repair history (${history.size}):")
		if (history.isEmpty()) {
			appendLine("- none")
		} else {
			history.forEach { attempt ->
				append("- ${attempt.recipeId}@${attempt.recipeVersion}: ${attempt.outcome}")
				append("; started=${attempt.startedAt}")
				append("; completed=${attempt.completedAt ?: "pending"}")
				append("; ${attempt.previousStatus}->${attempt.resultingStatus ?: "unknown"}")
				attempt.failureCategory?.let { append("; error=$it") }
				appendSanitizedInline("; summary", attempt.summary)
				appendSanitizedInline("; rollback", attempt.rollbackSummary)
				appendLine()
			}
		}
		append("No credentials, cookies, CAPTCHA solutions, or authenticated response bodies are included.")
	}

	private fun StringBuilder.appendSanitized(label: String, value: String?) {
		appendLine("$label: ${sanitizer.sanitize(value) ?: "none"}")
	}

	private fun StringBuilder.appendSanitizedInline(label: String, value: String?) {
		sanitizer.sanitize(value)?.let { append("$label=$it") }
	}
}
