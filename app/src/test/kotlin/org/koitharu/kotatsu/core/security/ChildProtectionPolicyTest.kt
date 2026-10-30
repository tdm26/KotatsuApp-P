package org.koitharu.kotatsu.core.security

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ChildProtectionPolicyTest {

	@Test
	fun `adult feed items are hidden by default while protection is enabled`() {
		assertTrue(ChildProtectionPolicy.shouldHideAdultFromFeed(true, false))
		assertFalse(ChildProtectionPolicy.shouldHideAdultFromFeed(true, true))
		assertFalse(ChildProtectionPolicy.shouldHideAdultFromFeed(false, false))
	}

	@Test
	fun `only adult items are censored and blocked`() {
		assertTrue(ChildProtectionPolicy.shouldCensor(true, true))
		assertTrue(ChildProtectionPolicy.shouldBlockOpen(true, true))
		assertFalse(ChildProtectionPolicy.shouldCensor(true, false))
		assertFalse(ChildProtectionPolicy.shouldBlockOpen(false, true))
	}
}
