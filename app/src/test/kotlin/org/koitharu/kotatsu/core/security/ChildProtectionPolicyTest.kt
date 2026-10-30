package org.koitharu.kotatsu.core.security

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ChildProtectionPolicyTest {

	@Test
	fun `adult cards are hidden by default and may be shown censored everywhere`() {
		assertTrue(ChildProtectionPolicy.shouldHideAdultCards(true, false))
		assertFalse(ChildProtectionPolicy.shouldHideAdultCards(true, true))
		assertFalse(ChildProtectionPolicy.shouldHideAdultCards(false, false))
		assertFalse(ChildProtectionPolicy.shouldShowCard(true, true, false))
		assertTrue(ChildProtectionPolicy.shouldShowCard(true, true, true))
		assertTrue(ChildProtectionPolicy.shouldShowCard(true, false, false))
		assertTrue(ChildProtectionPolicy.shouldShowCard(false, true, false))
	}

	@Test
	fun `only adult items are censored and blocked`() {
		assertTrue(ChildProtectionPolicy.shouldCensor(true, true))
		assertTrue(ChildProtectionPolicy.shouldBlockOpen(true, true))
		assertFalse(ChildProtectionPolicy.shouldCensor(true, false))
		assertFalse(ChildProtectionPolicy.shouldBlockOpen(false, true))
	}
}
