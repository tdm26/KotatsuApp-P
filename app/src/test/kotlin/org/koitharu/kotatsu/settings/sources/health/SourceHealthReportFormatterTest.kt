package org.koitharu.kotatsu.settings.sources.health

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.koitharu.kotatsu.sourcehealth.data.SourceDiagnosticSanitizer
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthRecord
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthStatus
import org.koitharu.kotatsu.sourcehealth.repair.SourceRepairAttemptOutcome
import org.koitharu.kotatsu.sourcehealth.repair.SourceRepairHistory

class SourceHealthReportFormatterTest {

	private val formatter = SourceHealthReportFormatter(SourceDiagnosticSanitizer())

	@Test
	fun `redacts secrets from health evidence and repair history`() {
		val report = formatter.format(
			health = SourceHealthRecord(
				sourceId = "TEST",
				status = SourceHealthStatus.TEMPORARY_FAILURE,
				configuredDomain = "example.org token=domain-secret",
				rootCause = "Authorization: Bearer health-secret",
				evidenceSummary = "session=evidence-secret",
			),
			history = listOf(
				SourceRepairHistory(
					id = 1,
					sourceId = "TEST",
					recipeId = "retry",
					recipeVersion = 1,
					outcome = SourceRepairAttemptOutcome.NOT_FIXED,
					startedAt = 1,
					completedAt = 2,
					previousStatus = SourceHealthStatus.TEMPORARY_FAILURE,
					resultingStatus = SourceHealthStatus.TEMPORARY_FAILURE,
					failureCategory = null,
					summary = "Cookie: repair-secret",
					rollbackSummary = "password=rollback-secret",
					regressionTestId = "test",
				),
			),
		)

		assertTrue(report.contains("[REDACTED]"))
		assertFalse(report.contains("domain-secret"))
		assertFalse(report.contains("health-secret"))
		assertFalse(report.contains("evidence-secret"))
		assertFalse(report.contains("repair-secret"))
		assertFalse(report.contains("rollback-secret"))
	}
}
