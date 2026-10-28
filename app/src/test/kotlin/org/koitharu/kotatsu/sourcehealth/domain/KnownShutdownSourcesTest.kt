package org.koitharu.kotatsu.sourcehealth.domain

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class KnownShutdownSourcesTest {

	@Test
	fun `verified closures are marked site shutdown`() {
		val record = KnownShutdownSources.recordOrNull("ONEPIECEEX")

		assertNotNull(record)
		assertEquals(SourceHealthStatus.CONFIRMED_UNAVAILABLE, record?.effectiveStatus)
		assertEquals(SourceHealthConfidence.CONFIRMED, record?.confidence)
	}

	@Test
	fun `temporary and unknown sources are not treated as shutdown`() {
		assertNull(KnownShutdownSources.recordOrNull("UNVERIFIED_TIMEOUT"))
		assertFalse(KnownShutdownSources.contains("UNVERIFIED_TIMEOUT"))
	}

	@Test
	fun `verified closure reason replaces stale parser failure`() {
		val stale = SourceHealthRecord(
			sourceId = "MANGAAY",
			status = SourceHealthStatus.PARSER_BROKEN,
			rootCause = "ParseException",
		)

		val shutdown = KnownShutdownSources.applyTo(stale)

		assertEquals(SourceHealthStatus.CONFIRMED_UNAVAILABLE, shutdown.status)
		assertEquals("The configured domain is parked for sale", shutdown.rootCause)
	}

	@Test
	fun `meaningful success restores a previously known shutdown`() {
		val working = SourceHealthRecord(
			sourceId = "MANGASEE",
			status = SourceHealthStatus.WORKING,
		)

		assertEquals(working, KnownShutdownSources.applyTo(working))
	}
}
