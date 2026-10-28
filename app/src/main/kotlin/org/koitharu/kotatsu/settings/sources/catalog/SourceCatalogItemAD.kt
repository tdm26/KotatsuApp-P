package org.koitharu.kotatsu.settings.sources.catalog

import androidx.annotation.StringRes
import androidx.core.content.ContextCompat
import androidx.core.view.isVisible
import androidx.core.view.updatePaddingRelative
import com.hannesdorfmann.adapterdelegates4.dsl.adapterDelegateViewBinding
import org.koitharu.kotatsu.R
import org.koitharu.kotatsu.core.model.getSummary
import org.koitharu.kotatsu.core.model.getTitle
import org.koitharu.kotatsu.core.ui.image.FaviconDrawable
import org.koitharu.kotatsu.core.ui.list.OnListItemClickListener
import org.koitharu.kotatsu.core.util.ext.drawableStart
import org.koitharu.kotatsu.core.util.ext.getThemeDimensionPixelOffset
import org.koitharu.kotatsu.core.util.ext.setTextAndVisible
import org.koitharu.kotatsu.databinding.ItemEmptyHintBinding
import org.koitharu.kotatsu.databinding.ItemSourceCatalogBinding
import org.koitharu.kotatsu.list.ui.model.ListModel
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthStatus
import androidx.appcompat.R as appcompatR

fun sourceCatalogItemSourceAD(
	listener: OnListItemClickListener<SourceCatalogItem.Source>
) = adapterDelegateViewBinding<SourceCatalogItem.Source, ListModel, ItemSourceCatalogBinding>(
	{ layoutInflater, parent ->
		ItemSourceCatalogBinding.inflate(layoutInflater, parent, false)
	},
) {

	binding.imageViewAdd.setOnClickListener { v ->
		listener.onItemLongClick(item, v)
	}
	binding.root.setOnClickListener { v ->
		listener.onItemClick(item, v)
	}
	val basePadding = context.getThemeDimensionPixelOffset(
		appcompatR.attr.listPreferredItemPaddingEnd,
		binding.root.paddingStart,
	)
	binding.root.updatePaddingRelative(
		end = (basePadding - context.resources.getDimensionPixelOffset(R.dimen.margin_small)).coerceAtLeast(0),
	)

	bind {
		binding.textViewTitle.text = item.source.getTitle(context)
		val healthStatus = item.healthStatus ?: SourceHealthStatus.PARSER_BROKEN.takeIf { item.source.isBroken }
		val summary = item.source.getSummary(context)
		binding.textViewDescription.text = healthStatus?.titleResId()?.let {
			context.getString(R.string.source_summary_pattern, summary, context.getString(it))
		} ?: summary
		binding.textViewDescription.drawableStart = if (
			healthStatus == SourceHealthStatus.CONFIRMED_UNAVAILABLE ||
			healthStatus == SourceHealthStatus.PARSER_BROKEN ||
			healthStatus == SourceHealthStatus.FIXING
		) {
			ContextCompat.getDrawable(context, R.drawable.ic_off_small)
		} else {
			null
		}
		FaviconDrawable(context, R.style.FaviconDrawable_Small, item.source.name)
		binding.imageViewIcon.setImageAsync(item.source)
	}
}

@StringRes
private fun SourceHealthStatus.titleResId(): Int = when (this) {
	SourceHealthStatus.WORKING -> R.string.source_health_working
	SourceHealthStatus.NEEDS_VERIFICATION -> R.string.source_health_needs_verification
	SourceHealthStatus.NEEDS_LOGIN -> R.string.source_health_needs_login
	SourceHealthStatus.RATE_LIMITED -> R.string.source_health_rate_limited
	SourceHealthStatus.TEMPORARY_FAILURE -> R.string.source_health_temporary_failure
	SourceHealthStatus.REGION_OR_NETWORK_RESTRICTED -> R.string.source_health_region_restricted
	SourceHealthStatus.PARSER_BROKEN -> R.string.source_health_needs_repair
	SourceHealthStatus.FIXING -> R.string.source_health_fixing
	SourceHealthStatus.RECHECK_PENDING -> R.string.source_health_recheck_pending
	SourceHealthStatus.CONFIRMED_UNAVAILABLE -> R.string.source_health_confirmed_unavailable
	SourceHealthStatus.UNKNOWN -> R.string.source_health_unknown
	SourceHealthStatus.STALE -> R.string.source_health_stale
}

fun sourceCatalogItemHintAD() = adapterDelegateViewBinding<SourceCatalogItem.Hint, ListModel, ItemEmptyHintBinding>(
	{ inflater, parent -> ItemEmptyHintBinding.inflate(inflater, parent, false) },
) {

	binding.buttonRetry.isVisible = false

	bind {
		binding.icon.setImageAsync(item.icon)
		binding.textPrimary.setText(item.title)
		binding.textSecondary.setTextAndVisible(item.text)
	}
}
