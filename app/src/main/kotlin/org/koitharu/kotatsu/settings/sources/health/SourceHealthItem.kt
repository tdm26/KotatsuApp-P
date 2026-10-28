package org.koitharu.kotatsu.settings.sources.health

import org.koitharu.kotatsu.list.ui.model.ListModel
import org.koitharu.kotatsu.parsers.model.MangaParserSource
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthRecord
import org.koitharu.kotatsu.sourcehealth.repair.SourceRepairHistory

data class SourceHealthItem(
	val source: MangaParserSource,
	val health: SourceHealthRecord,
	val canRepair: Boolean,
	val isBusy: Boolean,
) : ListModel {

	override fun areItemsTheSame(other: ListModel): Boolean = other is SourceHealthItem && other.source == source
}

data class SourceHealthOverview(
	val working: Int,
	val verification: Int,
	val needsRepair: Int,
	val temporary: Int,
	val hidden: Int,
	val unknown: Int,
) {
	val total: Int
		get() = working + verification + needsRepair + temporary + hidden + unknown
}

data class SourceHealthDetails(
	val source: MangaParserSource,
	val health: SourceHealthRecord,
	val history: List<SourceRepairHistory>,
	val redactedReport: String,
)
