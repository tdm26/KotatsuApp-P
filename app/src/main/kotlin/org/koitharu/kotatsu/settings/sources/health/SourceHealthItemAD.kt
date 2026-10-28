package org.koitharu.kotatsu.settings.sources.health

import android.text.format.DateUtils
import androidx.core.view.isVisible
import com.hannesdorfmann.adapterdelegates4.dsl.adapterDelegateViewBinding
import org.koitharu.kotatsu.R
import org.koitharu.kotatsu.core.model.getTitle
import org.koitharu.kotatsu.databinding.ItemSourceHealthBinding

fun sourceHealthItemAD(listener: SourceHealthItemListener) =
	adapterDelegateViewBinding<SourceHealthItem, SourceHealthItem, ItemSourceHealthBinding>(
		{ inflater, parent -> ItemSourceHealthBinding.inflate(inflater, parent, false) },
	) {
		binding.root.setOnClickListener { listener.onOpenSource(item) }
		binding.buttonCheck.setOnClickListener { listener.onCheckSource(item) }
		binding.buttonRepair.setOnClickListener { listener.onRepairSource(item) }

		bind {
			val status = item.health.effectiveStatus
			binding.textViewTitle.text = item.source.getTitle(context)
			binding.textViewStatus.setText(status.titleResId())
			binding.textViewEvidence.text = buildString {
				item.health.evidenceSummary?.takeIf(String::isNotBlank)?.let(::append)
				if (item.health.checkedAt > 0) {
					if (isNotEmpty()) append(" · ")
					append(
						DateUtils.getRelativeTimeSpanString(
							item.health.checkedAt,
							System.currentTimeMillis(),
							DateUtils.MINUTE_IN_MILLIS,
						),
					)
				}
				if (isEmpty()) append(context.getString(R.string.source_health_not_checked))
			}
			binding.imageViewIcon.setImageAsync(item.source)
			binding.progress.isVisible = item.isBusy
			binding.buttonCheck.isEnabled = !item.isBusy
			binding.buttonRepair.isVisible = item.canRepair
			binding.buttonRepair.isEnabled = !item.isBusy
		}
	}
