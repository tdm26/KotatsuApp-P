package org.koitharu.kotatsu.settings.sources.health

import android.os.Bundle
import android.view.View
import androidx.activity.viewModels
import androidx.core.app.ShareCompat
import androidx.core.graphics.Insets
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.isVisible
import androidx.core.view.updatePadding
import com.google.android.material.dialog.MaterialAlertDialogBuilder
import com.google.android.material.snackbar.Snackbar
import dagger.hilt.android.AndroidEntryPoint
import org.koitharu.kotatsu.R
import org.koitharu.kotatsu.core.exceptions.resolve.SnackbarErrorObserver
import org.koitharu.kotatsu.core.model.getTitle
import org.koitharu.kotatsu.core.nav.router
import org.koitharu.kotatsu.core.ui.BaseActivity
import org.koitharu.kotatsu.core.util.ext.observe
import org.koitharu.kotatsu.core.util.ext.observeEvent
import org.koitharu.kotatsu.databinding.ActivitySourceHealthBinding
import org.koitharu.kotatsu.parsers.model.MangaParserSource
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthStatus
import org.koitharu.kotatsu.sourcehealth.probe.SourceScanState
import org.koitharu.kotatsu.sourcehealth.verification.VerificationSessionCoordinator

@AndroidEntryPoint
class SourceHealthActivity : BaseActivity<ActivitySourceHealthBinding>(), SourceHealthItemListener {

	private val viewModel by viewModels<SourceHealthViewModel>()
	private lateinit var verificationSession: VerificationSessionCoordinator

	override fun onCreate(savedInstanceState: Bundle?) {
		super.onCreate(savedInstanceState)
		verificationSession = VerificationSessionCoordinator(
			pendingSourceId = savedInstanceState?.getString(STATE_VERIFICATION_SOURCE),
			hostWasPaused = savedInstanceState?.getBoolean(STATE_VERIFICATION_PAUSED) == true,
		)
		setContentView(ActivitySourceHealthBinding.inflate(layoutInflater))
		setDisplayHomeAsUp(isEnabled = true, showUpAsClose = false)
		val adapter = SourceHealthAdapter(this)
		viewBinding.recyclerView.adapter = adapter
		viewBinding.buttonCheckMine.setOnClickListener { viewModel.checkMySources() }
		viewBinding.buttonScanAll.setOnClickListener { confirmScanAll() }
		viewBinding.buttonPause.setOnClickListener { viewModel.pauseScan() }
		viewBinding.buttonResume.setOnClickListener { viewModel.resumeScan() }
		viewBinding.buttonCancel.setOnClickListener { viewModel.cancelScan() }
		viewBinding.switchAutoFix.isChecked = viewModel.autoFixEnabled.value
		viewBinding.switchAutoFix.setOnCheckedChangeListener { _, isChecked ->
			viewModel.setAutoFixEnabled(isChecked)
		}

		viewModel.items.observe(this, adapter)
		viewModel.overview.observe(this, ::showOverview)
		viewModel.operationProgress.observe(this) { progress ->
			viewBinding.progressScan.isVisible = progress != null
			viewBinding.textViewProgress.isVisible = progress != null
			if (progress != null) {
				viewBinding.progressScan.max = progress.total.coerceAtLeast(1)
				viewBinding.progressScan.setProgressCompat(progress.completed, true)
				viewBinding.textViewProgress.text = when (progress.phase) {
					SourceHealthOperationPhase.SCANNING -> getString(
						R.string.source_health_scan_progress,
						progress.completed,
						progress.total,
					)
					SourceHealthOperationPhase.AUTO_FIXING -> getString(
						R.string.source_health_auto_fix_progress,
						progress.completed,
						progress.total,
						progress.currentSourceId?.toSourceTitle().orEmpty(),
					)
				}
			}
			showScanState(viewModel.scanState.value)
		}
		viewModel.scanState.observe(this, ::showScanState)
		viewModel.autoFixEnabled.observe(this) { enabled ->
			if (viewBinding.switchAutoFix.isChecked != enabled) {
				viewBinding.switchAutoFix.isChecked = enabled
			}
		}
		viewModel.messages.observeEvent(this) {
			Snackbar.make(viewBinding.recyclerView, it, Snackbar.LENGTH_LONG).show()
		}
		viewModel.details.observeEvent(this, ::showDetails)
		viewModel.onError.observeEvent(this, SnackbarErrorObserver(viewBinding.recyclerView, null))
	}

	override fun onApplyWindowInsets(v: View, insets: WindowInsetsCompat): WindowInsetsCompat {
		val bars = insets.getInsets(WindowInsetsCompat.Type.systemBars())
		viewBinding.recyclerView.updatePadding(left = bars.left, right = bars.right, bottom = bars.bottom)
		viewBinding.appbar.updatePadding(left = bars.left, right = bars.right, top = bars.top)
		return WindowInsetsCompat.Builder(insets)
			.setInsets(WindowInsetsCompat.Type.systemBars(), Insets.NONE)
			.build()
	}

	override fun onCheckSource(item: SourceHealthItem) {
		viewModel.checkSource(item.source)
	}

	override fun onOpenSource(item: SourceHealthItem) {
		if (
			item.health.effectiveStatus == SourceHealthStatus.NEEDS_VERIFICATION ||
			item.health.effectiveStatus == SourceHealthStatus.NEEDS_LOGIN
		) {
			verificationSession.begin(item.source.name)
		}
		router.openList(item.source, null, null)
	}

	override fun onSourceSettings(item: SourceHealthItem) {
		router.openSourceSettings(item.source)
	}

	override fun onPause() {
		verificationSession.onHostPaused()
		super.onPause()
	}

	override fun onResume() {
		super.onResume()
		verificationSession.consumeRecheckOnResume()?.let { sourceId ->
			MangaParserSource.entries.find { it.name == sourceId }?.let(viewModel::checkSource)
		}
	}

	override fun onSaveInstanceState(outState: Bundle) {
		verificationSession.snapshot().let { state ->
			outState.putString(STATE_VERIFICATION_SOURCE, state.pendingSourceId)
			outState.putBoolean(STATE_VERIFICATION_PAUSED, state.hostWasPaused)
		}
		super.onSaveInstanceState(outState)
	}

	override fun onShowDetails(item: SourceHealthItem) {
		viewModel.showDetails(item)
	}

	override fun onRepairSource(item: SourceHealthItem) {
		viewModel.repairSource(item.source)
	}

	private fun showOverview(overview: SourceHealthOverview) {
		viewBinding.textViewOverview.text = getString(
			R.string.source_health_overview_format,
			overview.working,
			overview.verification,
			overview.needsRepair,
			overview.temporary,
			overview.hidden,
			overview.unknown,
		)
	}

	private fun showDetails(details: SourceHealthDetails) {
		MaterialAlertDialogBuilder(this)
			.setTitle(details.source.getTitle(this))
			.setMessage(details.redactedReport)
			.setNegativeButton(android.R.string.cancel, null)
			.setNeutralButton(R.string.source_health_override) { _, _ -> showOverride(details) }
			.setPositiveButton(R.string.source_health_share_report) { _, _ ->
				ShareCompat.IntentBuilder(this)
					.setType("text/plain")
					.setText(details.redactedReport)
					.setChooserTitle(R.string.source_health_share_report)
					.startChooser()
			}
			.show()
	}

	private fun showOverride(details: SourceHealthDetails) {
		val statuses = arrayOf<SourceHealthStatus?>(
			null,
			SourceHealthStatus.WORKING,
			SourceHealthStatus.NEEDS_VERIFICATION,
			SourceHealthStatus.UNKNOWN,
			SourceHealthStatus.CONFIRMED_UNAVAILABLE,
		)
		val labels = arrayOf(
			getString(R.string.source_health_override_automatic),
			getString(R.string.source_health_override_working),
			getString(R.string.source_health_override_verification),
			getString(R.string.source_health_override_unknown),
			getString(R.string.source_health_override_unavailable),
		)
		val selected = statuses.indexOf(details.health.userOverride).coerceAtLeast(0)
		MaterialAlertDialogBuilder(this)
			.setTitle(R.string.source_health_override)
			.setSingleChoiceItems(labels, selected) { dialog, which ->
				viewModel.setUserOverride(details.source, statuses[which])
				dialog.dismiss()
			}
			.setNegativeButton(android.R.string.cancel, null)
			.show()
	}

	private fun showScanState(state: SourceScanState?) {
		val isScanning = state != null
		val isProbePhase = viewModel.operationProgress.value?.phase != SourceHealthOperationPhase.AUTO_FIXING
		viewBinding.layoutScanControls.isVisible = isScanning
		viewBinding.buttonPause.isVisible = isProbePhase && state == SourceScanState.RUNNING
		viewBinding.buttonResume.isVisible = isProbePhase && state == SourceScanState.PAUSED
		viewBinding.buttonCheckMine.isEnabled = !isScanning
		viewBinding.buttonScanAll.isEnabled = !isScanning
	}

	private fun String.toSourceTitle(): String =
		MangaParserSource.entries.find { it.name == this }?.getTitle(this@SourceHealthActivity) ?: this

	private fun confirmScanAll() {
		MaterialAlertDialogBuilder(this)
			.setTitle(R.string.source_health_scan_all)
			.setMessage(R.string.source_health_scan_all_confirm)
			.setNegativeButton(android.R.string.cancel, null)
			.setPositiveButton(R.string.source_health_scan_all) { _, _ -> viewModel.scanAll() }
			.show()
	}

	private companion object {
		const val STATE_VERIFICATION_SOURCE = "verification_source"
		const val STATE_VERIFICATION_PAUSED = "verification_paused"
	}
}
