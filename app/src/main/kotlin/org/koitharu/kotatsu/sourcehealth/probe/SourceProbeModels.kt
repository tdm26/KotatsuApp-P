package org.koitharu.kotatsu.sourcehealth.probe

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.first
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthRecord
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthStatus

enum class SourceProbeDepth {
	CATALOG,
	CATALOG_AND_DETAILS,
}

enum class SourceScanState {
	RUNNING,
	PAUSED,
	CANCELLED,
}

data class SourceScanProgress(
	val checked: Int,
	val total: Int,
	val currentSourceId: String?,
	val lastRecord: SourceHealthRecord?,
	val statusCounts: Map<SourceHealthStatus, Int>,
)

class SourceScanController {

	private val mutableState = MutableStateFlow(SourceScanState.RUNNING)
	val state: StateFlow<SourceScanState> = mutableState

	fun pause() {
		mutableState.compareAndSet(SourceScanState.RUNNING, SourceScanState.PAUSED)
	}

	fun resume() {
		mutableState.compareAndSet(SourceScanState.PAUSED, SourceScanState.RUNNING)
	}

	fun cancel() {
		mutableState.value = SourceScanState.CANCELLED
	}

	internal suspend fun awaitRunning() {
		when (mutableState.first { it != SourceScanState.PAUSED }) {
			SourceScanState.CANCELLED -> throw CancellationException("Source scan cancelled")
			SourceScanState.RUNNING -> Unit
			SourceScanState.PAUSED -> error("Unexpected paused state")
		}
	}
}

interface SourceProber {

	fun domainKey(sourceId: String): String

	suspend fun probe(sourceId: String, depth: SourceProbeDepth): SourceHealthRecord
}
