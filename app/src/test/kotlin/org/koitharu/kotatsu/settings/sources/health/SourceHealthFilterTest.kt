package org.koitharu.kotatsu.settings.sources.health

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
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
	fun `validated working source leaves needs repair category`() {
		assertTrue(SourceHealthFilter.NEEDS_REPAIR.matches(SourceHealthStatus.PARSER_BROKEN))
		assertTrue(SourceHealthFilter.WORKING.matches(SourceHealthStatus.WORKING))
		assertEquals(false, SourceHealthFilter.NEEDS_REPAIR.matches(SourceHealthStatus.WORKING))
	}
}
