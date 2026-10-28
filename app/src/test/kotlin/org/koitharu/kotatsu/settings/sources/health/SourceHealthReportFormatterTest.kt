package org.koitharu.kotatsu.settings.sources.health

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.koitharu.kotatsu.parsers.model.MangaParserSource
import org.koitharu.kotatsu.sourcehealth.data.SourceDiagnosticSanitizer
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthConfidence
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthErrorCategory
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthRecord
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthStatus
import org.koitharu.kotatsu.sourcehealth.domain.SourceOperation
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

	@Test
	fun `problem report is redacted categorized and ready for Codex`() {
		val source = MangaParserSource.entries.first()
		val report = formatter.formatProblemSites(
			items = listOf(
				SourceHealthItem(
					source = source,
					health = SourceHealthRecord(
						sourceId = source.name,
						status = SourceHealthStatus.PARSER_BROKEN,
						configuredDomain = "example.org token=domain-secret",
						errorCategory = SourceHealthErrorCategory.PARSER_CHANGED,
						operation = SourceOperation.CATALOG,
						rootCause = "Authorization: Bearer root-secret",
						evidenceSummary = "session=evidence-secret",
						confidence = SourceHealthConfidence.HIGH,
						checkedAt = 123,
					),
					canRepair = false,
					isBusy = false,
				),
			),
			generatedAt = 0,
		)

		requireNotNull(report)
		assertEquals(1, report.problemCount)
		assertEquals(1, report.parserCodeCandidateCount)
		assertTrue(report.fileName.endsWith(".md"))
		assertTrue(report.content.contains("## Codex repair request"))
		assertTrue(report.content.contains("## Parser-code candidates (1)"))
		assertTrue(report.content.contains(source.name))
		assertTrue(report.content.contains("cannot rewrite compiled Kotlin parser code"))
		assertTrue(report.content.contains("[REDACTED]"))
		assertFalse(report.content.contains("domain-secret"))
		assertFalse(report.content.contains("root-secret"))
		assertFalse(report.content.contains("evidence-secret"))
	}

	@Test
	fun `working and unverified sources do not create a problem report`() {
		val source = MangaParserSource.entries.first()
		val items = listOf(SourceHealthStatus.WORKING, SourceHealthStatus.UNKNOWN, SourceHealthStatus.STALE).map {
			SourceHealthItem(
				source = source,
				health = SourceHealthRecord(sourceId = source.name, status = it),
				canRepair = false,
				isBusy = false,
			)
		}

		assertNull(formatter.formatProblemSites(items, generatedAt = 0))
	}

	@Test
	fun `problem report keeps captcha timeout down and shutdown separate`() {
		val sources = MangaParserSource.entries.filterNot { it.isBroken }.take(4)
		val records = listOf(
			SourceHealthRecord(
				sourceId = sources[0].name,
				status = SourceHealthStatus.NEEDS_VERIFICATION,
				errorCategory = SourceHealthErrorCategory.CAPTCHA,
			),
			SourceHealthRecord(
				sourceId = sources[1].name,
				status = SourceHealthStatus.TEMPORARY_FAILURE,
				errorCategory = SourceHealthErrorCategory.TIMEOUT,
			),
			SourceHealthRecord(
				sourceId = sources[2].name,
				status = SourceHealthStatus.TEMPORARY_FAILURE,
				errorCategory = SourceHealthErrorCategory.DNS,
			),
			SourceHealthRecord(
				sourceId = sources[3].name,
				status = SourceHealthStatus.CONFIRMED_UNAVAILABLE,
			),
		)
		val report = formatter.formatProblemSites(
			items = sources.zip(records).map { (source, health) ->
				SourceHealthItem(source, health, canRepair = false, isBusy = false)
			},
			generatedAt = 0,
		)

		requireNotNull(report)
		assertTrue(report.content.contains("## Captcha / Login (1)"))
		assertTrue(report.content.contains("## Timeout (1)"))
		assertTrue(report.content.contains("## Down Site — Needs Fix (1)"))
		assertTrue(report.content.contains("## Site Shutdown (1)"))
	}
}
