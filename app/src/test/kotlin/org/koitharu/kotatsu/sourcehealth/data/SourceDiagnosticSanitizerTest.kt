package org.koitharu.kotatsu.sourcehealth.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SourceDiagnosticSanitizerTest {

	private val sanitizer = SourceDiagnosticSanitizer()

	@Test
	fun `redacts common credential fields`() {
		val result = sanitizer.sanitize(
			"Authorization: Bearer top-secret, cookie=session-id; password=hunter2 token=abc source failed",
		).orEmpty()

		assertFalse(result.contains("top-secret"))
		assertFalse(result.contains("session-id"))
		assertFalse(result.contains("hunter2"))
		assertFalse(result.contains("token=abc"))
		assertTrue(result.contains("source failed"))
	}

	@Test
	fun `limits diagnostic length`() {
		assertEquals(512, sanitizer.sanitize("x".repeat(600))?.length)
	}

	@Test
	fun `blank diagnostic is not persisted`() {
		assertNull(sanitizer.sanitize("   "))
	}
}
