package org.koitharu.kotatsu.sourcehealth.verification

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class VerificationSessionCoordinatorTest {

	@Test
	fun `verification return requests exactly one parser recheck`() {
		val coordinator = VerificationSessionCoordinator()

		coordinator.begin("TOPMANHUA")
		assertNull(coordinator.consumeRecheckOnResume())

		coordinator.onHostPaused()
		assertEquals("TOPMANHUA", coordinator.consumeRecheckOnResume())
		assertNull(coordinator.consumeRecheckOnResume())
	}

	@Test
	fun `pending verification survives host recreation without creating a loop`() {
		val first = VerificationSessionCoordinator()
		first.begin("TOPMANHUA")
		first.onHostPaused()
		val state = first.snapshot()
		val restored = VerificationSessionCoordinator(state.pendingSourceId, state.hostWasPaused)

		assertEquals("TOPMANHUA", restored.consumeRecheckOnResume())
		assertNull(restored.consumeRecheckOnResume())
	}
}
