package org.koitharu.kotatsu.sourcehealth.probe

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.channelFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.joinAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.sync.withPermit
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthStatus
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger
import javax.inject.Inject

class SourceProbeBatchRunner @Inject constructor(
	private val prober: SourceProber,
	private val safetyPolicy: SourceScanSafetyPolicy,
) {
	internal constructor(prober: SourceProber) : this(
		prober = prober,
		safetyPolicy = SourceScanSafetyPolicy(
			SourceScanEnvironment {
				SourceScanEnvironmentSnapshot(
					isOnline = true,
					isMetered = false,
					isDataSaverRestricted = false,
					isPowerSaveMode = false,
					batteryPercent = 100,
					isCharging = true,
				)
			},
		),
	)

	internal var maxConcurrency: Int = DEFAULT_MAX_CONCURRENCY
	internal var domainCooldownMs: Long = DEFAULT_DOMAIN_COOLDOWN_MS

	fun scan(
		sourceIds: Collection<String>,
		depth: SourceProbeDepth,
		controller: SourceScanController,
		kind: SourceScanKind = SourceScanKind.PRIORITIZED,
	): Flow<SourceScanProgress> = channelFlow {
		safetyPolicy.requireAllowed(kind)
		val sources = sourceIds.distinct()
		require(sources.size <= MAX_SCAN_SOURCES) { "Too many sources: ${sources.size}" }
		val semaphore = Semaphore(maxConcurrency)
		val domainGates = ConcurrentHashMap<String, Mutex>()
		val domainLastStart = ConcurrentHashMap<String, Long>()
		val checked = AtomicInteger()
		val statusCounts = ConcurrentHashMap<SourceHealthStatus, AtomicInteger>()
		val progressChannel = Channel<SourceScanProgress>(Channel.UNLIMITED)

		val forwardProgress = launch {
			for (progress in progressChannel) {
				send(progress)
			}
		}
		try {
			progressChannel.send(SourceScanProgress(0, sources.size, null, null, emptyMap()))
			coroutineScope {
				val cancelWatcher = launch {
					controller.state.first { it == SourceScanState.CANCELLED }
					this@coroutineScope.cancel(CancellationException("Source scan cancelled"))
				}
				try {
					sources.map { sourceId ->
						launch {
							semaphore.withPermit {
								controller.awaitRunning()
								safetyPolicy.requireAllowed(kind)
								val domain = prober.domainKey(sourceId)
								val domainGate = domainGates.getOrPut(domain) { Mutex() }
								val record = domainGate.withLock {
									controller.awaitRunning()
									safetyPolicy.requireAllowed(kind)
									val waitMs = domainCooldownMs - (
										System.currentTimeMillis() - (domainLastStart[domain] ?: 0L)
										)
									if (waitMs > 0) delay(waitMs)
									domainLastStart[domain] = System.currentTimeMillis()
									prober.probe(sourceId, depth)
								}
								statusCounts.getOrPut(record.effectiveStatus) { AtomicInteger() }.incrementAndGet()
								progressChannel.send(
									SourceScanProgress(
										checked = checked.incrementAndGet(),
										total = sources.size,
										currentSourceId = sourceId,
										lastRecord = record,
										statusCounts = statusCounts.mapValues { it.value.get() },
									),
								)
							}
						}
					}.joinAll()
				} finally {
					cancelWatcher.cancel()
				}
			}
		} finally {
			progressChannel.close()
			forwardProgress.join()
		}
	}

	private companion object {
		const val DEFAULT_MAX_CONCURRENCY = 3
		const val DEFAULT_DOMAIN_COOLDOWN_MS = 1_500L
		const val MAX_SCAN_SOURCES = 2_000
	}
}
