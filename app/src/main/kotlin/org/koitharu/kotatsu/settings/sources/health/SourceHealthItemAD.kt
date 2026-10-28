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
		binding.root.setOnClickListener { listener.onShowDetails(item) }
		binding.buttonCheck.setOnClickListener { listener.onCheckSource(item) }
		binding.buttonRepair.setOnClickListener { listener.onRepairSource(item) }
		binding.buttonDetails.setOnClickListener { listener.onShowDetails(item) }
		binding.buttonOpen.setOnClickListener { listener.onOpenSource(item) }
		binding.buttonSettings.setOnClickListener { listener.onSourceSettings(item) }

		bind {
			val status = item.health.effectiveStatus
			binding.textViewTitle.text = item.source.getTitle(context)
			binding.textViewStatus.setText(status.titleResId())
			binding.textViewEvidence.text = buildString {
				item.health.evidenceSummary?.takeIf(String::isNotBlank)?.let(::append)
				if (isEmpty() && item.source.isBroken && item.health.checkedAt == 0L) {
					append(context.getString(R.string.source_health_static_broken_evidence))
				}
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
			binding.buttonDetails.isEnabled = !item.isBusy
			binding.buttonOpen.isEnabled = !item.isBusy
			binding.buttonSettings.isEnabled = !item.isBusy
			binding.buttonOpen.setText(
				if (
					status == org.koitharu.kotatsu.sourcehealth.domain.SourceHealthStatus.NEEDS_VERIFICATION ||
					status == org.koitharu.kotatsu.sourcehealth.domain.SourceHealthStatus.NEEDS_LOGIN
				) {
					R.string.source_health_verify_open
				} else {
					R.string.source_health_open_source
				},
			)
		}
	}
