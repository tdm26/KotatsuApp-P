package org.koitharu.kotatsu.reader.ui.pager.vm

/** Limits automatic image reloads without affecting explicit user retries. */
internal class PageImageRetryLimiter(
	private val maxAutomaticRetries: Int = 1,
) {

	private var boundPageId: Long? = null
	private var attempts: Int = 0

	init {
		require(maxAutomaticRetries >= 0)
	}

	fun bind(pageId: Long) {
		if (boundPageId != pageId) {
			boundPageId = pageId
			attempts = 0
		}
	}

	fun tryAcquire(pageId: Long): Boolean {
		if (boundPageId != pageId || attempts >= maxAutomaticRetries) {
			return false
		}
		attempts++
		return true
	}

	fun reset() {
		boundPageId = null
		attempts = 0
	}
}
