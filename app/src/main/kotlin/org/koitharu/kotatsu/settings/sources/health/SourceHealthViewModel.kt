package org.koitharu.kotatsu.settings.sources.health

import androidx.lifecycle.viewModelScope
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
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
import org.koitharu.kotatsu.sourcehealth.domain.KnownShutdownSources
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthRecord
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthStatus
import org.koitharu.kotatsu.sourcehealth.probe.SourceProbeDepth
import org.koitharu.kotatsu.sourcehealth.probe.SourceProbeRunner
import org.koitharu.kotatsu.sourcehealth.probe.SourceScanKind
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
	private val scanSession: SourceHealthScanSession,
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
	val operationProgress: StateFlow<SourceHealthOperationProgress?> = scanSession.progress
	val scanState: StateFlow<SourceScanState?> = scanSession.scanState
	val scanOutcomes = scanSession.outcomes
	val scanErrors = scanSession.errors
	val autoFixEnabled = MutableStateFlow(settings.isSourceHealthAutoFixEnabled)
	val messages = MutableEventFlow<Int>()
	val details = MutableEventFlow<SourceHealthDetails>()
	val problemReports = MutableEventFlow<SourceProblemReport>()

	private val allItems: StateFlow<List<SourceHealthItem>> = combine(
		healthRepository.observeAll(),
		knownSourceIds,
		busySourceIds,
		scanState,
		scanSession.sourceIds,
	) { records, known, busy, scan, activeScanSourceIds ->
		val recordsById = records.associateBy(SourceHealthRecord::sourceId)
		(known + recordsById.keys + activeScanSourceIds + KnownShutdownSources.sourceIds).mapNotNull { sourceId ->
			val source = MangaParserSource.entries.find { it.name == sourceId } ?: return@mapNotNull null
			val record = recordsById[sourceId] ?: KnownShutdownSources.recordOrNull(sourceId) ?: SourceHealthRecord(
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
			items.filter { filter.matches(it.health) }
		}
	}.stateIn(viewModelScope + Dispatchers.Default, SharingStarted.Eagerly, emptyList())

	val overview: StateFlow<SourceHealthOverview> = allItems.combine(operationProgress) { items, _ ->
		SourceHealthOverview(
			working = items.count { SourceHealthFilter.WORKING.matches(it.health) },
			verification = items.count { SourceHealthFilter.VERIFICATION.matches(it.health) },
			downNeedsFix = items.count { SourceHealthFilter.NEEDS_REPAIR.matches(it.health) },
			timeout = items.count { SourceHealthFilter.TEMPORARY.matches(it.health) },
			shutdown = items.count { SourceHealthFilter.HIDDEN.matches(it.health) },
			unknown = items.count { SourceHealthFilter.NOT_CHECKED.matches(it.health) },
		)
	}.stateIn(viewModelScope + Dispatchers.Default, SharingStarted.Eagerly, SourceHealthOverview(0, 0, 0, 0, 0, 0))

	init {
		launchJob(Dispatchers.IO) {
			knownSourceIds.value = sourcesRepository.getHealthCheckSources().mapTo(LinkedHashSet(), MangaParserSource::name)
		}
	}

	fun checkMySources() {
		launchJob(Dispatchers.IO) {
			handleScanStart(
				scanSession.start(
					sourcesRepository.getHealthCheckSources().map(MangaParserSource::name),
					SourceScanKind.PRIORITIZED,
				),
			)
		}
	}

	fun scanAll() {
		handleScanStart(
			scanSession.start(
				sourcesRepository.allMangaSources.map(MangaParserSource::name),
				SourceScanKind.EXHAUSTIVE,
			),
		)
	}

	fun checkSource(source: MangaParserSource) {
		if (scanState.value != null || source.name in busySourceIds.value) return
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
		if (scanState.value != null || source.name in busySourceIds.value) return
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
		scanSession.pause()
	}

	fun resumeScan() {
		scanSession.resume()
	}

	fun cancelScan() {
		scanSession.cancel()
	}

	private fun handleScanStart(result: SourceHealthScanStartResult) {
		when (result) {
			SourceHealthScanStartResult.Started,
			SourceHealthScanStartResult.AlreadyRunning -> Unit
			SourceHealthScanStartResult.Empty -> messages.call(R.string.source_health_nothing_to_check)
			SourceHealthScanStartResult.Failed -> Unit // The session exposes the startup error through scanErrors.
			is SourceHealthScanStartResult.Blocked -> messages.call(result.issue.messageResId())
		}
	}

	private fun hasCompatibleRepair(health: SourceHealthRecord): Boolean =
		repairRegistry.matching(SourceRepairContext(health, System.currentTimeMillis())).isNotEmpty()

	private suspend fun maybeAutoRepair(health: SourceHealthRecord): Boolean {
		if (!autoFixEnabled.value || !hasCompatibleRepair(health)) return false
		repairEngine.repair(health.sourceId)
		return true
	}

}
