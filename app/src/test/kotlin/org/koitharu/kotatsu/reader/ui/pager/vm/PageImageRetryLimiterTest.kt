package org.koitharu.kotatsu.reader.ui.pager.vm

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PageImageRetryLimiterTest {

	@Test
	fun `automatic retry is granted only once for a page`() {
		val limiter = PageImageRetryLimiter()
		limiter.bind(10L)

		assertTrue(limiter.tryAcquire(10L))
		assertFalse(limiter.tryAcquire(10L))
	}

	@Test
	fun `rebinding same page does not start a retry loop`() {
		val limiter = PageImageRetryLimiter()
		limiter.bind(10L)
		assertTrue(limiter.tryAcquire(10L))

		limiter.bind(10L)

		assertFalse(limiter.tryAcquire(10L))
	}

	@Test
	fun `binding another page gives that page one retry`() {
		val limiter = PageImageRetryLimiter()
		limiter.bind(10L)
		assertTrue(limiter.tryAcquire(10L))

		limiter.bind(20L)

		assertFalse(limiter.tryAcquire(10L))
		assertTrue(limiter.tryAcquire(20L))
	}

	@Test
	fun `recycled holder starts a fresh page session`() {
		val limiter = PageImageRetryLimiter()
		limiter.bind(10L)
		assertTrue(limiter.tryAcquire(10L))

		limiter.reset()
		limiter.bind(10L)

		assertTrue(limiter.tryAcquire(10L))
	}
}
