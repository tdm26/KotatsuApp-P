package org.koitharu.kotatsu.settings.sources.health

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthErrorCategory
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthRecord
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthStatus

class SourceHealthFilterTest {

	@Test
	fun `every health status belongs to exactly one dashboard category`() {
		SourceHealthStatus.entries.forEach { status ->
			val matches = SourceHealthFilter.entries.filter { it.matches(status) }
			assertEquals(status.name, 1, matches.size)
		}
	}

	@Test
	fun `validated working source leaves down needs fix category`() {
		assertTrue(SourceHealthFilter.NEEDS_REPAIR.matches(SourceHealthStatus.PARSER_BROKEN))
		assertTrue(SourceHealthFilter.WORKING.matches(SourceHealthStatus.WORKING))
		assertEquals(false, SourceHealthFilter.NEEDS_REPAIR.matches(SourceHealthStatus.WORKING))
	}

	@Test
	fun `timeout is separate from other unavailable errors`() {
		val timeout = SourceHealthRecord(
			sourceId = "TIMEOUT",
			status = SourceHealthStatus.TEMPORARY_FAILURE,
			errorCategory = SourceHealthErrorCategory.TIMEOUT,
		)
		val dns = timeout.copy(sourceId = "DNS", errorCategory = SourceHealthErrorCategory.DNS)

		assertTrue(SourceHealthFilter.TEMPORARY.matches(timeout))
		assertEquals(false, SourceHealthFilter.NEEDS_REPAIR.matches(timeout))
		assertTrue(SourceHealthFilter.NEEDS_REPAIR.matches(dns))
		assertEquals(false, SourceHealthFilter.TEMPORARY.matches(dns))
	}
}
