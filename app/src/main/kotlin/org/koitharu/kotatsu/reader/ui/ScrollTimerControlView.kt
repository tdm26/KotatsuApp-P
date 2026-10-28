package org.koitharu.kotatsu.reader.ui

import android.content.Context
import android.util.AttributeSet
import android.view.LayoutInflater
import android.view.View
import android.widget.CompoundButton
import androidx.constraintlayout.widget.ConstraintLayout
import androidx.core.view.isGone
import androidx.core.view.isVisible
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.lifecycleScope
import androidx.transition.Slide
import androidx.transition.TransitionManager
import com.google.android.material.slider.LabelFormatter
import com.google.android.material.slider.Slider
import dagger.hilt.android.AndroidEntryPoint
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.plus
import org.koitharu.kotatsu.R
import org.koitharu.kotatsu.core.prefs.AppSettings
import org.koitharu.kotatsu.core.prefs.ReaderMode
import org.koitharu.kotatsu.core.prefs.observeAsStateFlow
import org.koitharu.kotatsu.core.util.ext.isAnimationsEnabled
import org.koitharu.kotatsu.core.util.ext.observe
import org.koitharu.kotatsu.core.util.ext.parentView
import org.koitharu.kotatsu.databinding.ViewScrollTimerBinding
import java.util.concurrent.TimeUnit
import javax.inject.Inject
import kotlin.math.abs
import kotlin.math.roundToInt

@AndroidEntryPoint
class ScrollTimerControlView @JvmOverloads constructor(
	context: Context,
	attrs: AttributeSet? = null,
) : ConstraintLayout(context, attrs), CompoundButton.OnCheckedChangeListener, Slider.OnChangeListener,
	View.OnClickListener, LabelFormatter {

	@Inject
	lateinit var settings: AppSettings

	var onVisibilityChangeListener: OnVisibilityChangeListener? = null

	private val binding = ViewScrollTimerBinding.inflate(LayoutInflater.from(context), this)
	private var scrollTimer: ScrollTimer? = null
	private var readerMode: ReaderMode = ReaderMode.STANDARD

	init {
		binding.switchScrollTimer.setOnCheckedChangeListener(this)
		binding.sliderTimer.addOnChangeListener(this)
		binding.sliderResumeDelay.addOnChangeListener(this)
		binding.sliderTimer.setLabelFormatter(this)
		binding.sliderResumeDelay.setLabelFormatter { value ->
			context.getString(R.string.seconds_value, value)
		}
		binding.buttonClose.setOnClickListener(this)
		binding.buttonFab.setOnClickListener(this)
		binding.buttonSpeedSlow.setOnClickListener(this)
		binding.buttonSpeedComfort.setOnClickListener(this)
		binding.buttonSpeedFast.setOnClickListener(this)
		binding.buttonSpeedTurbo.setOnClickListener(this)
		binding.buttonFab.isGone = resources.getBoolean(R.bool.is_tablet)
		setPadding(0, 0, 0, context.resources.getDimensionPixelOffset(R.dimen.margin_normal))
	}

	fun attach(timer: ScrollTimer, lifecycleOwner: LifecycleOwner) {
		scrollTimer = timer
		timer.isActive.observe(lifecycleOwner) {
			binding.switchScrollTimer.setOnCheckedChangeListener(null)
			binding.switchScrollTimer.isChecked = it
			binding.switchScrollTimer.setOnCheckedChangeListener(this)
		}
		settings.observeAsStateFlow(
			scope = lifecycleOwner.lifecycleScope + Dispatchers.Default,
			key = AppSettings.KEY_READER_AUTOSCROLL_SPEED,
			valueProducer = { readerAutoscrollSpeed },
		).observe(lifecycleOwner) {
			if (abs(it - binding.sliderTimer.value) > 0.0001f) {
				binding.sliderTimer.value = it.coerceIn(
					binding.sliderTimer.valueFrom,
					binding.sliderTimer.valueTo,
				)
			}
			updateDescription()
		}
		settings.observeAsStateFlow(
			scope = lifecycleOwner.lifecycleScope + Dispatchers.Default,
			key = AppSettings.KEY_READER_AUTOSCROLL_RESUME_DELAY,
			valueProducer = { readerAutoscrollResumeDelayMs },
		).observe(lifecycleOwner) {
			val seconds = it / 1_000f
			if (abs(seconds - binding.sliderResumeDelay.value) > 0.0001f) {
				binding.sliderResumeDelay.value = seconds
			}
			updateDescription()
		}
		settings.observeAsStateFlow(
			scope = lifecycleOwner.lifecycleScope + Dispatchers.Default,
			key = AppSettings.KEY_READER_AUTOSCROLL_FAB,
			valueProducer = { isReaderAutoscrollFabVisible },
		).observe(lifecycleOwner) {
			binding.buttonFab.isChecked = it
		}
		updateDescription()
	}

	fun onReaderModeChanged(mode: ReaderMode) {
		readerMode = mode
		updateDescription()
	}

	override fun onClick(v: View) {
		when (v.id) {
			R.id.button_close -> hide()
			R.id.button_fab -> settings.isReaderAutoscrollFabVisible = !settings.isReaderAutoscrollFabVisible
			R.id.button_speed_slow -> settings.readerAutoscrollSpeed = 0.15f
			R.id.button_speed_comfort -> settings.readerAutoscrollSpeed = 0.38f
			R.id.button_speed_fast -> settings.readerAutoscrollSpeed = 0.68f
			R.id.button_speed_turbo -> settings.readerAutoscrollSpeed = 0.92f
		}
	}

	override fun getFormattedValue(value: Float): String = context.getString(
		R.string.autoscroll_speed_value,
		AutoScrollMotion.speedDpPerSecond(value).roundToInt(),
	)

	override fun onValueChange(slider: Slider, value: Float, fromUser: Boolean) {
		if (fromUser) {
			when (slider.id) {
				R.id.slider_timer -> settings.readerAutoscrollSpeed = value
				R.id.slider_resume_delay -> settings.readerAutoscrollResumeDelayMs = (value * 1_000).roundToInt()
			}
		}
		updateDescription()
	}

	override fun onCheckedChanged(buttonView: CompoundButton, isChecked: Boolean) {
		scrollTimer?.setActive(isChecked)
	}

	override fun setVisibility(visibility: Int) {
		super.setVisibility(visibility)
		onVisibilityChangeListener?.onVisibilityChanged(this, visibility)
	}

	fun show() {
		setupVisibilityTransition()
		isVisible = true
	}

	fun hide() {
		setupVisibilityTransition()
		isVisible = false
	}

	fun showOrHide() {
		setupVisibilityTransition()
		isVisible = !isVisible
	}

	private fun setupVisibilityTransition() {
		if (context.isAnimationsEnabled) {
			val sceneRoot = parentView ?: return
			val transition = Slide()
			transition.addTarget(this)
			TransitionManager.beginDelayedTransition(sceneRoot, transition)
		}
	}

	private fun updateDescription() {
		if (scrollTimer == null) return
		val speed = settings.readerAutoscrollSpeed
		val resumeSeconds = settings.readerAutoscrollResumeDelayMs / 1_000f
		binding.textViewDescription.text = if (readerMode == ReaderMode.WEBTOON) {
			context.getString(
				R.string.autoscroll_continuous_description,
				AutoScrollMotion.speedDpPerSecond(speed).roundToInt(),
				resumeSeconds,
			)
		} else {
			context.getString(
				R.string.autoscroll_paged_description,
				TimeUnit.MILLISECONDS.toSeconds(AutoScrollMotion.pageDwellMillis(speed)),
				resumeSeconds,
			)
		}
		binding.textViewDescription.isVisible = true
	}

	fun interface OnVisibilityChangeListener {

		fun onVisibilityChanged(v: View, visibility: Int)
	}
}
