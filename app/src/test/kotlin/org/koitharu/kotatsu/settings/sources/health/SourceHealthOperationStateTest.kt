package org.koitharu.kotatsu.settings.sources.health

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SourceHealthOperationStateTest {

	@Test
	fun `completed scan transitions to visible auto fix phase then clears`() {
		val state = SourceHealthOperationState()
		state.update(
			SourceHealthOperationProgress(
				phase = SourceHealthOperationPhase.SCANNING,
				completed = 1_256,
				total = 1_256,
				currentSourceId = "LAST_SCAN_SOURCE",
			),
		)
		state.update(
			SourceHealthOperationProgress(
				phase = SourceHealthOperationPhase.AUTO_FIXING,
				completed = 1,
				total = 3,
				currentSourceId = "FIRST_REPAIR_SOURCE",
			),
		)

		assertEquals(SourceHealthOperationPhase.AUTO_FIXING, state.progress.value?.phase)
		assertEquals("FIRST_REPAIR_SOURCE", state.progress.value?.currentSourceId)

		state.clear()

		assertNull(state.progress.value)
	}

	@Test
	fun `auto fix planning is bounded and reports deferred work`() {
		val candidates = (1..25).toList()

		val plan = planAutoFix(candidates, enabled = true)

		assertEquals(MAX_AUTO_FIX_ATTEMPTS_PER_SCAN, plan.attempts.size)
		assertEquals(5, plan.deferredCount)
	}

	@Test
	fun `disabled auto fix schedules no work or misleading deferred warning`() {
		val plan = planAutoFix((1..25).toList(), enabled = false)

		assertEquals(emptyList<Int>(), plan.attempts)
		assertEquals(0, plan.deferredCount)
	}
}
