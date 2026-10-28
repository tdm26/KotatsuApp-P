package org.koitharu.kotatsu.settings.sources.health

import android.content.Context
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import org.koitharu.kotatsu.core.prefs.AppSettings
import org.koitharu.kotatsu.core.util.ext.EventFlow
import org.koitharu.kotatsu.core.util.ext.MutableEventFlow
import org.koitharu.kotatsu.core.util.ext.call
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthRecord
import org.koitharu.kotatsu.sourcehealth.probe.SourceProbeBatchRunner
import org.koitharu.kotatsu.sourcehealth.probe.SourceProbeDepth
import org.koitharu.kotatsu.sourcehealth.probe.SourceScanController
import org.koitharu.kotatsu.sourcehealth.probe.SourceScanKind
import org.koitharu.kotatsu.sourcehealth.probe.SourceScanSafetyException
import org.koitharu.kotatsu.sourcehealth.probe.SourceScanSafetyIssue
import org.koitharu.kotatsu.sourcehealth.probe.SourceScanSafetyPolicy
import org.koitharu.kotatsu.sourcehealth.probe.SourceScanState
import org.koitharu.kotatsu.sourcehealth.repair.SourceRepairContext
import org.koitharu.kotatsu.sourcehealth.repair.SourceRepairEngine
import org.koitharu.kotatsu.sourcehealth.repair.SourceRepairRegistry
import javax.inject.Inject
import javax.inject.Singleton

/**
 * Process-scoped owner for a Source Health batch operation.
 *
 * A scan must outlive the activity that displays it: opening a source or leaving
 * and returning to Source Health reconnects to these state flows and the same job.
 */
@Singleton
class SourceHealthScanSession @Inject constructor(
	@ApplicationContext private val context: Context,
	private val batchRunner: SourceProbeBatchRunner,
	private val scanSafetyPolicy: SourceScanSafetyPolicy,
	private val repairRegistry: SourceRepairRegistry,
	private val repairEngine: SourceRepairEngine,
	private val settings: AppSettings,
) {

	private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
	private val state = SourceHealthScanSessionState()
	private var scanJob: Job? = null
	private var scanController: SourceScanController? = null
	private val mutableOutcomes = MutableEventFlow<SourceHealthScanOutcome>()
	private val mutableErrors = MutableEventFlow<Throwable>()

	val progress: StateFlow<SourceHealthOperationProgress?> = state.progress
	val scanState: StateFlow<SourceScanState?> = state.scanState
	val sourceIds: StateFlow<Set<String>> = state.sourceIds
	val outcomes: EventFlow<SourceHealthScanOutcome> = mutableOutcomes
	val errors: EventFlow<Throwable> = mutableErrors

	@Synchronized
	fun start(sourceIds: Collection<String>, kind: SourceScanKind): SourceHealthScanStartResult {
		if (scanJob?.isActive == true) return SourceHealthScanStartResult.AlreadyRunning
		scanSafetyPolicy.currentIssue(kind)?.let {
			return SourceHealthScanStartResult.Blocked(it)
		}
		val ids = sourceIds.distinct()
		if (ids.isEmpty()) return SourceHealthScanStartResult.Empty

		val controller = SourceScanController()
		scanController = controller
		state.begin(ids)
		if (!SourceHealthScanService.start(context)) {
			clearOperation()
			val error = IllegalStateException("Android could not start the source-health foreground service")
			mutableErrors.call(error)
			return SourceHealthScanStartResult.Failed
		}
		val job = scope.launch(start = CoroutineStart.LAZY) {
			runScan(ids, kind, controller)
		}
		scanJob = job
		job.start()
		return SourceHealthScanStartResult.Started
	}

	fun pause() {
		if (state.scanState.value != SourceScanState.RUNNING) return
		scanController?.pause()
		state.setScanState(SourceScanState.PAUSED)
	}

	fun resume() {
		if (state.scanState.value != SourceScanState.PAUSED) return
		scanController?.resume()
		state.setScanState(SourceScanState.RUNNING)
	}

	fun cancel() {
		if (state.scanState.value == null) return
		scanController?.cancel()
		state.setScanState(SourceScanState.CANCELLED)
		scanJob?.cancel(CancellationException("Source scan cancelled"))
	}

	private suspend fun runScan(
		ids: List<String>,
		kind: SourceScanKind,
		controller: SourceScanController,
	) {
		val autoFixCandidates = LinkedHashMap<String, SourceHealthRecord>()
		try {
			batchRunner.scan(ids, SourceProbeDepth.CATALOG_AND_DETAILS, controller, kind).collect {
				state.update(
					SourceHealthOperationProgress(
						phase = SourceHealthOperationPhase.SCANNING,
						completed = it.checked,
						total = it.total,
						currentSourceId = it.currentSourceId,
					),
				)
				it.lastRecord?.let { record ->
					if (settings.isSourceHealthAutoFixEnabled && hasCompatibleRepair(record)) {
						autoFixCandidates[record.sourceId] = record
					}
				}
			}
			val autoFixPlan = planAutoFix(autoFixCandidates.values, settings.isSourceHealthAutoFixEnabled)
			var attemptedRepair = false
			for ((index, record) in autoFixPlan.attempts.withIndex()) {
				state.update(
					SourceHealthOperationProgress(
						phase = SourceHealthOperationPhase.AUTO_FIXING,
						completed = index + 1,
						total = autoFixPlan.attempts.size,
						currentSourceId = record.sourceId,
					),
				)
				attemptedRepair = maybeAutoRepair(record) || attemptedRepair
			}
			mutableOutcomes.call(
				when {
					autoFixPlan.deferredCount > 0 -> SourceHealthScanOutcome.AutoFixLimitComplete
					attemptedRepair -> SourceHealthScanOutcome.AutoFixComplete
					else -> SourceHealthScanOutcome.Complete
				},
			)
		} catch (e: SourceScanSafetyException) {
			mutableOutcomes.call(SourceHealthScanOutcome.Blocked(e.issue))
		} catch (_: CancellationException) {
			mutableOutcomes.call(SourceHealthScanOutcome.Canceled)
		} catch (e: Exception) {
			mutableErrors.call(e)
		} finally {
			clearOperation()
		}
	}

	private fun clearOperation() {
		scanController = null
		state.clear()
		synchronized(this) {
			scanJob = null
		}
	}

	private fun hasCompatibleRepair(health: SourceHealthRecord): Boolean =
		repairRegistry.matching(SourceRepairContext(health, System.currentTimeMillis())).isNotEmpty()

	private suspend fun maybeAutoRepair(health: SourceHealthRecord): Boolean {
		if (!settings.isSourceHealthAutoFixEnabled || !hasCompatibleRepair(health)) return false
		repairEngine.repair(health.sourceId)
		return true
	}
}

sealed interface SourceHealthScanStartResult {
	data object Started : SourceHealthScanStartResult
	data object AlreadyRunning : SourceHealthScanStartResult
	data object Empty : SourceHealthScanStartResult
	data object Failed : SourceHealthScanStartResult
	data class Blocked(val issue: SourceScanSafetyIssue) : SourceHealthScanStartResult
}

sealed interface SourceHealthScanOutcome {
	data object Complete : SourceHealthScanOutcome
	data object AutoFixComplete : SourceHealthScanOutcome
	data object AutoFixLimitComplete : SourceHealthScanOutcome
	data object Canceled : SourceHealthScanOutcome
	data class Blocked(val issue: SourceScanSafetyIssue) : SourceHealthScanOutcome
}
