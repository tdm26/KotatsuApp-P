package org.koitharu.kotatsu.core.security

import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ChildProtectionPinTest {

	@Test
	fun `created pin verifies but a different pin does not`() {
		val encoded = ChildProtectionPin.create("4826")

		assertTrue(ChildProtectionPin.verify("4826", encoded))
		assertFalse(ChildProtectionPin.verify("4827", encoded))
	}

	@Test
	fun `same pin uses a different salt`() {
		assertNotEquals(ChildProtectionPin.create("4826"), ChildProtectionPin.create("4826"))
	}

	@Test
	fun `malformed hashes and pins fail closed`() {
		assertFalse(ChildProtectionPin.verify("4826", "broken"))
		assertFalse(ChildProtectionPin.verify("12", ChildProtectionPin.create("4826")))
		assertFalse(ChildProtectionPin.verify("abcd", ChildProtectionPin.create("4826")))
	}
}
