package org.koitharu.kotatsu.settings.sources.health

import androidx.lifecycle.viewModelScope
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.plus
import org.koitharu.kotatsu.R
import org.koitharu.kotatsu.core.prefs.AppSettings
import org.koitharu.kotatsu.core.ui.BaseViewModel
import org.koitharu.kotatsu.core.util.ext.MutableEventFlow
import org.koitharu.kotatsu.core.util.ext.call
import org.koitharu.kotatsu.explore.data.MangaSourcesRepository
import org.koitharu.kotatsu.parsers.model.MangaParserSource
import org.koitharu.kotatsu.sourcehealth.data.SourceHealthRepository
import org.koitharu.kotatsu.sourcehealth.data.SourceRepairRepository
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthRecord
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthStatus
import org.koitharu.kotatsu.sourcehealth.probe.SourceProbeBatchRunner
import org.koitharu.kotatsu.sourcehealth.probe.SourceProbeDepth
import org.koitharu.kotatsu.sourcehealth.probe.SourceProbeRunner
import org.koitharu.kotatsu.sourcehealth.probe.SourceScanKind
import org.koitharu.kotatsu.sourcehealth.probe.SourceScanSafetyException
import org.koitharu.kotatsu.sourcehealth.probe.SourceScanSafetyIssue
import org.koitharu.kotatsu.sourcehealth.probe.SourceScanSafetyPolicy
import org.koitharu.kotatsu.sourcehealth.probe.SourceScanController
import org.koitharu.kotatsu.sourcehealth.probe.SourceScanState
import org.koitharu.kotatsu.sourcehealth.repair.SourceRepairContext
import org.koitharu.kotatsu.sourcehealth.repair.SourceRepairEngine
import org.koitharu.kotatsu.sourcehealth.repair.SourceRepairRegistry
import org.koitharu.kotatsu.sourcehealth.repair.SourceRepairResult
import javax.inject.Inject

@HiltViewModel
class SourceHealthViewModel @Inject constructor(
	private val sourcesRepository: MangaSourcesRepository,
	private val healthRepository: SourceHealthRepository,
	private val probeRunner: SourceProbeRunner,
	private val batchRunner: SourceProbeBatchRunner,
	private val scanSafetyPolicy: SourceScanSafetyPolicy,
	private val repairRegistry: SourceRepairRegistry,
	private val repairEngine: SourceRepairEngine,
	private val repairRepository: SourceRepairRepository,
	private val reportFormatter: SourceHealthReportFormatter,
	private val settings: AppSettings,
) : BaseViewModel() {

	private val knownSourceIds = MutableStateFlow<Set<String>>(emptySet())
	private val busySourceIds = MutableStateFlow<Set<String>>(emptySet())
	private val selectedFilterMutable = MutableStateFlow<SourceHealthFilter?>(null)
	private val latestProblemReportMutable = MutableStateFlow<SourceProblemReport?>(null)
	val selectedFilter: StateFlow<SourceHealthFilter?> = selectedFilterMutable
	val latestProblemReport: StateFlow<SourceProblemReport?> = latestProblemReportMutable
	private val operationState = SourceHealthOperationState()
	private var scanJob: Job? = null
	private var scanController: SourceScanController? = null

	val operationProgress: StateFlow<SourceHealthOperationProgress?> = operationState.progress
	val scanState = MutableStateFlow<SourceScanState?>(null)
	val autoFixEnabled = MutableStateFlow(settings.isSourceHealthAutoFixEnabled)
	val messages = MutableEventFlow<Int>()
	val details = MutableEventFlow<SourceHealthDetails>()
	val problemReports = MutableEventFlow<SourceProblemReport>()

	private val allItems: StateFlow<List<SourceHealthItem>> = combine(
		healthRepository.observeAll(),
		knownSourceIds,
		busySourceIds,
		scanState,
	) { records, known, busy, scan ->
		val recordsById = records.associateBy(SourceHealthRecord::sourceId)
		(known + recordsById.keys).mapNotNull { sourceId ->
			val source = MangaParserSource.entries.find { it.name == sourceId } ?: return@mapNotNull null
			val record = recordsById[sourceId] ?: SourceHealthRecord(
				sourceId = sourceId,
				status = if (source.isBroken) SourceHealthStatus.PARSER_BROKEN else SourceHealthStatus.UNKNOWN,
			)
			SourceHealthItem(
				source = source,
				health = record,
				canRepair = repairRegistry.matching(SourceRepairContext(record, System.currentTimeMillis())).isNotEmpty(),
				isBusy = sourceId in busy || scan != null,
			)
		}.sortedWith(compareBy<SourceHealthItem>({ it.health.effectiveStatus.sortPriority() }, { it.source.name }))
	}.stateIn(viewModelScope + Dispatchers.Default, SharingStarted.Eagerly, emptyList())

	val items: StateFlow<List<SourceHealthItem>> = combine(allItems, selectedFilterMutable) { items, filter ->
		if (filter == null) {
			items
		} else {
			items.filter { filter.matches(it.health.effectiveStatus) }
		}
	}.stateIn(viewModelScope + Dispatchers.Default, SharingStarted.Eagerly, emptyList())

	val overview: StateFlow<SourceHealthOverview> = allItems.combine(operationProgress) { items, _ ->
		val statuses = items.map { it.health.effectiveStatus }
		SourceHealthOverview(
			working = statuses.count(SourceHealthFilter.WORKING::matches),
			verification = statuses.count(SourceHealthFilter.VERIFICATION::matches),
			needsRepair = statuses.count(SourceHealthFilter.NEEDS_REPAIR::matches),
			temporary = statuses.count(SourceHealthFilter.TEMPORARY::matches),
			hidden = statuses.count(SourceHealthFilter.HIDDEN::matches),
			unknown = statuses.count(SourceHealthFilter.NOT_CHECKED::matches),
		)
	}.stateIn(viewModelScope + Dispatchers.Default, SharingStarted.Eagerly, SourceHealthOverview(0, 0, 0, 0, 0, 0))

	init {
		launchJob(Dispatchers.IO) {
			knownSourceIds.value = sourcesRepository.getHealthCheckSources().mapTo(LinkedHashSet(), MangaParserSource::name)
		}
	}

	fun checkMySources() {
		launchJob(Dispatchers.IO) {
			startScan(sourcesRepository.getHealthCheckSources(), SourceScanKind.PRIORITIZED)
		}
	}

	fun scanAll() {
		val issue = scanSafetyPolicy.currentIssue(SourceScanKind.EXHAUSTIVE)
		if (issue != null) {
			messages.call(issue.messageResId())
			return
		}
		startScan(sourcesRepository.allMangaSources, SourceScanKind.EXHAUSTIVE)
	}

	fun checkSource(source: MangaParserSource) {
		if (scanJob?.isActive == true || source.name in busySourceIds.value) return
		knownSourceIds.update { it + source.name }
		busySourceIds.update { it + source.name }
		launchJob(Dispatchers.IO) {
			try {
				val health = probeRunner.probe(source.name, SourceProbeDepth.CATALOG_AND_DETAILS)
				messages.call(
					if (maybeAutoRepair(health)) {
						R.string.source_health_check_auto_fix_complete
					} else {
						R.string.source_health_check_complete
					},
				)
			} finally {
				busySourceIds.update { it - source.name }
			}
		}
	}

	fun setAutoFixEnabled(enabled: Boolean) {
		settings.isSourceHealthAutoFixEnabled = enabled
		autoFixEnabled.value = enabled
	}

	fun setFilter(filter: SourceHealthFilter?) {
		selectedFilterMutable.value = filter
	}

	fun createProblemReport() {
		launchJob(Dispatchers.Default) {
			val report = reportFormatter.formatProblemSites(
				items = allItems.first { it.isNotEmpty() },
				generatedAt = System.currentTimeMillis(),
			)
			if (report == null) {
				messages.call(R.string.source_health_no_problem_sites)
			} else {
				latestProblemReportMutable.value = report
				problemReports.call(report)
			}
		}
	}

	fun repairSource(source: MangaParserSource) {
		if (scanJob?.isActive == true || source.name in busySourceIds.value) return
		busySourceIds.update { it + source.name }
		launchJob(Dispatchers.IO) {
			try {
				messages.call(
					when (repairEngine.repair(source.name)) {
						is SourceRepairResult.Fixed -> R.string.source_health_repair_fixed
						is SourceRepairResult.NotFixed -> R.string.source_health_repair_not_fixed
						is SourceRepairResult.Failed -> R.string.source_health_repair_failed
						is SourceRepairResult.Rejected -> R.string.source_health_repair_unavailable
					},
				)
			} finally {
				busySourceIds.update { it - source.name }
			}
		}
	}

	fun showDetails(item: SourceHealthItem) {
		launchJob(Dispatchers.IO) {
			val health = healthRepository.get(item.source.name) ?: item.health
			val history = repairRepository.observeHistory(item.source.name).first()
			details.call(
				SourceHealthDetails(
					source = item.source,
					health = health,
					history = history,
					redactedReport = reportFormatter.format(health, history),
				),
			)
		}
	}

	fun setUserOverride(source: MangaParserSource, status: SourceHealthStatus?) {
		launchJob(Dispatchers.IO) {
			healthRepository.setUserOverride(source.name, status, System.currentTimeMillis())
			messages.call(R.string.source_health_override_updated)
		}
	}

	fun pauseScan() {
		scanController?.pause()
		scanState.value = SourceScanState.PAUSED
	}

	fun resumeScan() {
		scanController?.resume()
		scanState.value = SourceScanState.RUNNING
	}

	fun cancelScan() {
		scanController?.cancel()
		scanJob?.cancel(CancellationException("Source scan cancelled"))
		scanState.value = SourceScanState.CANCELLED
	}

	private fun startScan(sources: Collection<MangaParserSource>, kind: SourceScanKind) {
		if (scanJob?.isActive == true) return
		val ids = sources.map(MangaParserSource::name).distinct()
		if (ids.isEmpty()) {
			messages.call(R.string.source_health_nothing_to_check)
			return
		}
		knownSourceIds.update { it + ids }
		val controller = SourceScanController()
		scanController = controller
		scanState.value = SourceScanState.RUNNING
		operationState.update(SourceHealthOperationProgress(
			phase = SourceHealthOperationPhase.SCANNING,
			completed = 0,
			total = ids.size,
			currentSourceId = null,
		))
		scanJob = viewModelScope.launch(Dispatchers.IO) {
			val autoFixCandidates = LinkedHashMap<String, SourceHealthRecord>()
			try {
				batchRunner.scan(ids, SourceProbeDepth.CATALOG_AND_DETAILS, controller, kind).collect {
					operationState.update(SourceHealthOperationProgress(
						phase = SourceHealthOperationPhase.SCANNING,
						completed = it.checked,
						total = it.total,
						currentSourceId = it.currentSourceId,
					))
					it.lastRecord?.let { record ->
						if (autoFixEnabled.value && hasCompatibleRepair(record)) {
							autoFixCandidates[record.sourceId] = record
						}
					}
				}
				val autoFixPlan = planAutoFix(autoFixCandidates.values, autoFixEnabled.value)
				var attemptedRepair = false
				for ((index, record) in autoFixPlan.attempts.withIndex()) {
					operationState.update(SourceHealthOperationProgress(
						phase = SourceHealthOperationPhase.AUTO_FIXING,
						completed = index + 1,
						total = autoFixPlan.attempts.size,
						currentSourceId = record.sourceId,
					))
					attemptedRepair = maybeAutoRepair(record) || attemptedRepair
				}
				messages.call(
					if (autoFixPlan.deferredCount > 0) {
						R.string.source_health_scan_auto_fix_limit_complete
					} else if (attemptedRepair) {
						R.string.source_health_scan_auto_fix_complete
					} else {
						R.string.source_health_scan_complete
					},
				)
			} catch (e: SourceScanSafetyException) {
				messages.call(e.issue.messageResId())
			} catch (_: CancellationException) {
				messages.call(R.string.canceled)
			} finally {
				scanController = null
				scanState.value = null
				operationState.clear()
				scanJob = null
			}
		}
	}

	private fun hasCompatibleRepair(health: SourceHealthRecord): Boolean =
		repairRegistry.matching(SourceRepairContext(health, System.currentTimeMillis())).isNotEmpty()

	private suspend fun maybeAutoRepair(health: SourceHealthRecord): Boolean {
		if (!autoFixEnabled.value || !hasCompatibleRepair(health)) return false
		repairEngine.repair(health.sourceId)
		return true
	}

	private fun SourceScanSafetyIssue.messageResId(): Int = when (this) {
		SourceScanSafetyIssue.OFFLINE -> R.string.source_health_scan_blocked_offline
		SourceScanSafetyIssue.DATA_SAVER -> R.string.source_health_scan_blocked_data_saver
		SourceScanSafetyIssue.METERED_NETWORK -> R.string.source_health_scan_blocked_metered
		SourceScanSafetyIssue.POWER_SAVER -> R.string.source_health_scan_blocked_power_saver
		SourceScanSafetyIssue.LOW_BATTERY -> R.string.source_health_scan_blocked_low_battery
	}
}
