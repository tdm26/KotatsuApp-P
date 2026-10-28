package org.koitharu.kotatsu.sourcehealth.verification

/**
 * Tracks a user-initiated verification/login trip outside the Source Health screen.
 *
 * The coordinator deliberately emits at most one recheck when the host resumes. It does not open
 * a browser, solve a challenge, or retry again if verification is still required.
 */
class VerificationSessionCoordinator(
	pendingSourceId: String? = null,
	hostWasPaused: Boolean = false,
) {

	private var pendingSourceId = pendingSourceId
	private var hostWasPaused = hostWasPaused && pendingSourceId != null

	fun begin(sourceId: String) {
		pendingSourceId = sourceId
		hostWasPaused = false
	}

	fun onHostPaused() {
		if (pendingSourceId != null) {
			hostWasPaused = true
		}
	}

	fun consumeRecheckOnResume(): String? {
		if (!hostWasPaused) return null
		val result = pendingSourceId
		pendingSourceId = null
		hostWasPaused = false
		return result
	}

	fun snapshot(): State = State(pendingSourceId, hostWasPaused)

	data class State(
		val pendingSourceId: String?,
		val hostWasPaused: Boolean,
	)
}
