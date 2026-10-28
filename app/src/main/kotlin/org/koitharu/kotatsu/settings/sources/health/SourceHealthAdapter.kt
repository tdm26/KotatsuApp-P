package org.koitharu.kotatsu.settings.sources.health

import org.koitharu.kotatsu.core.ui.BaseListAdapter
import org.koitharu.kotatsu.list.ui.adapter.ListItemType

class SourceHealthAdapter(listener: SourceHealthItemListener) : BaseListAdapter<SourceHealthItem>() {

	init {
		addDelegate(ListItemType.INFO, sourceHealthItemAD(listener))
	}
}

interface SourceHealthItemListener {

	fun onOpenSource(item: SourceHealthItem)

	fun onSourceSettings(item: SourceHealthItem)

	fun onShowDetails(item: SourceHealthItem)

	fun onCheckSource(item: SourceHealthItem)

	fun onRepairSource(item: SourceHealthItem)
}
