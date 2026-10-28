package org.koitharu.kotatsu.sourcehealth.probe

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthRecord
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthStatus
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

class SourceProbeBatchRunnerTest {

	@Test
	fun `scan uses bounded concurrency and reports progress`() = runTest {
		val prober = FakeProber(delayMs = 10)
		val runner = SourceProbeBatchRunner(prober).apply {
			maxConcurrency = 2
			domainCooldownMs = 0
		}
		val sources = (1..6).map { "SOURCE_$it" }

		val progress = runner.scan(sources, SourceProbeDepth.CATALOG, SourceScanController()).toList()

		assertEquals(0, progress.first().checked)
		assertEquals(sources.size, progress.last().checked)
		assertTrue(prober.maxConcurrent.get() in 1..2)
		assertEquals(sources.size, progress.last().statusCounts[SourceHealthStatus.WORKING])
	}

	@Test
	fun `sources sharing a domain are serialized`() = runTest {
		val prober = FakeProber(delayMs = 10, sharedDomain = "same.example")
		val runner = SourceProbeBatchRunner(prober).apply {
			maxConcurrency = 3
			domainCooldownMs = 0
		}

		runner.scan(listOf("A", "B", "C"), SourceProbeDepth.CATALOG, SourceScanController()).toList()

		assertEquals(1, prober.maxByDomain.getValue("same.example").get())
	}

	@Test
	fun `paused scan does not start probes until resumed`() = runTest {
		val prober = FakeProber(delayMs = 10)
		val runner = SourceProbeBatchRunner(prober).apply {
			maxConcurrency = 2
			domainCooldownMs = 0
		}
		val controller = SourceScanController().also { it.pause() }
		val result = async {
			runner.scan(listOf("A", "B"), SourceProbeDepth.CATALOG, controller).toList()
		}

		runCurrent()
		assertEquals(0, prober.concurrent.get())
		controller.resume()

		assertEquals(2, result.await().last().checked)
	}

	@Test
	fun `full registry sized mock scan remains request bounded`() = runTest {
		val prober = FakeProber(delayMs = 1)
		val runner = SourceProbeBatchRunner(prober).apply {
			maxConcurrency = 3
			domainCooldownMs = 0
		}
		val sources = (1..1_256).map { "SOURCE_$it" }

		val progress = runner.scan(sources, SourceProbeDepth.CATALOG, SourceScanController()).toList()

		assertEquals(sources.size + 1, progress.size)
		assertEquals(sources.size, progress.last().checked)
		assertEquals(3, prober.maxConcurrent.get())
		assertEquals(sources.size, progress.last().statusCounts[SourceHealthStatus.WORKING])
	}

	@Test
	fun `cancel stops a running scan before remaining probes start`() = runTest {
		val prober = FakeProber(delayMs = 1_000)
		val runner = SourceProbeBatchRunner(prober).apply {
			maxConcurrency = 3
			domainCooldownMs = 0
		}
		val controller = SourceScanController()
		val result = async {
			runner.scan((1..100).map { "SOURCE_$it" }, SourceProbeDepth.CATALOG, controller).toList()
		}
		runCurrent()
		assertEquals(3, prober.concurrent.get())

		controller.cancel()
		var wasCancelled = false
		try {
			result.await()
		} catch (_: CancellationException) {
			wasCancelled = true
		}

		assertTrue(wasCancelled)
		assertTrue(prober.concurrent.get() <= 3)
	}

	@Test
	fun `exhaustive scan stops when runtime safety changes`() = runTest {
		val prober = FakeProber(delayMs = 1)
		var safetyChecks = 0
		val safetyPolicy = SourceScanSafetyPolicy(
			SourceScanEnvironment {
				safetyChecks++
				SourceScanEnvironmentSnapshot(
					isOnline = safetyChecks <= 3,
					isMetered = false,
					isDataSaverRestricted = false,
					isPowerSaveMode = false,
					batteryPercent = 100,
					isCharging = false,
				)
			},
		)
		val runner = SourceProbeBatchRunner(prober, safetyPolicy).apply {
			maxConcurrency = 1
			domainCooldownMs = 0
		}
		var issue: SourceScanSafetyIssue? = null

		try {
			runner.scan(
				sourceIds = listOf("A", "B", "C"),
				depth = SourceProbeDepth.CATALOG,
				controller = SourceScanController(),
				kind = SourceScanKind.EXHAUSTIVE,
			).toList()
		} catch (e: SourceScanSafetyException) {
			issue = e.issue
		}

		assertEquals(SourceScanSafetyIssue.OFFLINE, issue)
		assertEquals(1, prober.started.get())
	}

	private class FakeProber(
		private val delayMs: Long,
		private val sharedDomain: String? = null,
	) : SourceProber {

		val concurrent = AtomicInteger()
		val started = AtomicInteger()
		val maxConcurrent = AtomicInteger()
		val concurrentByDomain = ConcurrentHashMap<String, AtomicInteger>()
		val maxByDomain = ConcurrentHashMap<String, AtomicInteger>()

		override fun domainKey(sourceId: String): String = sharedDomain ?: "$sourceId.example"

		override suspend fun probe(sourceId: String, depth: SourceProbeDepth): SourceHealthRecord {
			started.incrementAndGet()
			val domain = domainKey(sourceId)
			val current = concurrent.incrementAndGet()
			maxConcurrent.updateAndGet { maxOf(it, current) }
			val domainCurrent = concurrentByDomain.getOrPut(domain) { AtomicInteger() }.incrementAndGet()
			maxByDomain.getOrPut(domain) { AtomicInteger() }.updateAndGet { maxOf(it, domainCurrent) }
			try {
				delay(delayMs)
				return SourceHealthRecord(sourceId = sourceId, status = SourceHealthStatus.WORKING)
			} finally {
				concurrent.decrementAndGet()
				concurrentByDomain.getValue(domain).decrementAndGet()
			}
		}
	}
}
