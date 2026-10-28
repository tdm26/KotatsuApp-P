package org.koitharu.kotatsu.reader.ui

import android.content.res.Resources
import android.os.SystemClock
import android.view.Choreographer
import android.view.MotionEvent
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.lifecycleScope
import dagger.assisted.Assisted
import dagger.assisted.AssistedFactory
import dagger.assisted.AssistedInject
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.launchIn
import kotlinx.coroutines.flow.onEach
import org.koitharu.kotatsu.core.prefs.AppSettings
import org.koitharu.kotatsu.core.prefs.observeAsFlow
private const val NANOS_PER_SECOND = 1_000_000_000f

class ScrollTimer @AssistedInject constructor(
	@Assisted resources: Resources,
	@Assisted private val listener: ReaderControlDelegate.OnInteractionListener,
	@Assisted lifecycleOwner: LifecycleOwner,
	settings: AppSettings,
) : Choreographer.FrameCallback {

	private val coroutineScope = lifecycleOwner.lifecycleScope
	private val choreographer = Choreographer.getInstance()
	private val motion = AutoScrollMotion()
	private val density = resources.displayMetrics.density
	private var frameCallbackPosted = false
	private var lastFrameTimeNanos = 0L
	private var blockedMillis = 0f
	private var elapsedSinceAttemptMillis = 0f
	private var speedPreference = settings.readerAutoscrollSpeed
	private var interactionPauseMillis = settings.readerAutoscrollResumeDelayMs

	var speedDpPerSecond: Float = AutoScrollMotion.speedDpPerSecond(speedPreference)
		private set
	var pageSwitchDelay: Long = AutoScrollMotion.pageDwellMillis(speedPreference)
		private set
	private var resumeAt = 0L
	private var isTouchDown = false
	private val isRunning = MutableStateFlow(false)

	val isActive: StateFlow<Boolean>
		get() = isRunning

	init {
		lifecycleOwner.lifecycle.addObserver(object : DefaultLifecycleObserver {
			override fun onDestroy(owner: LifecycleOwner) {
				setActive(false)
				owner.lifecycle.removeObserver(this)
			}
		})
		settings.observeAsFlow(AppSettings.KEY_READER_AUTOSCROLL_SPEED) {
			readerAutoscrollSpeed
		}.flowOn(Dispatchers.Default)
			.onEach {
				onSpeedChanged(it)
			}.launchIn(coroutineScope)
		settings.observeAsFlow(AppSettings.KEY_READER_AUTOSCROLL_RESUME_DELAY) {
			readerAutoscrollResumeDelayMs
		}.flowOn(Dispatchers.Default)
			.onEach {
				interactionPauseMillis = it
			}.launchIn(coroutineScope)
	}

	fun setActive(value: Boolean) {
		if (isRunning.value != value) {
			isRunning.value = value
			resetMotion()
			if (value) postFrameCallback() else removeFrameCallback()
		}
	}

	fun onUserInteraction() {
		resumeAt = SystemClock.elapsedRealtime() + interactionPauseMillis
	}

	fun onTouchEvent(event: MotionEvent) {
		when (event.actionMasked) {
			MotionEvent.ACTION_DOWN -> {
				isTouchDown = true
			}

			MotionEvent.ACTION_UP,
			MotionEvent.ACTION_CANCEL -> {
				isTouchDown = false
			}
		}
	}

	private fun onSpeedChanged(speed: Float) {
		speedPreference = speed.coerceIn(0f, 1f)
		speedDpPerSecond = AutoScrollMotion.speedDpPerSecond(speedPreference)
		pageSwitchDelay = AutoScrollMotion.pageDwellMillis(speedPreference)
	}

	override fun doFrame(frameTimeNanos: Long) {
		frameCallbackPosted = false
		if (!isRunning.value) return
		if (!listener.isReaderResumed()) {
			lastFrameTimeNanos = 0L
			postFrameCallback()
			return
		}
		if (lastFrameTimeNanos == 0L) {
			lastFrameTimeNanos = frameTimeNanos
			postFrameCallback()
			return
		}
		val frameSeconds = (frameTimeNanos - lastFrameTimeNanos) / NANOS_PER_SECOND
		lastFrameTimeNanos = frameTimeNanos
		val boundedFrameMillis = frameSeconds.coerceIn(0f, 0.1f) * 1_000f
		val paused = isPaused()
		if (paused) {
			elapsedSinceAttemptMillis = 0f
		} else {
			elapsedSinceAttemptMillis += boundedFrameMillis
		}
		val distance = motion.nextDistance(
			frameSeconds = frameSeconds,
			paused = paused,
			pixelsPerSecond = speedDpPerSecond * density,
		)
		if (distance > 0) {
			if (listener.scrollBy(distance, false)) {
				blockedMillis = 0f
			} else if (!paused) {
				blockedMillis += elapsedSinceAttemptMillis
				if (blockedMillis >= pageSwitchDelay) {
					listener.switchPageBy(1)
					blockedMillis = 0f
				}
			}
			elapsedSinceAttemptMillis = 0f
		}
		postFrameCallback()
	}

	private fun isPaused(): Boolean {
		return isTouchDown || resumeAt > SystemClock.elapsedRealtime()
	}

	private fun postFrameCallback() {
		if (!frameCallbackPosted) {
			frameCallbackPosted = true
			choreographer.postFrameCallback(this)
		}
	}

	private fun removeFrameCallback() {
		if (frameCallbackPosted) {
			choreographer.removeFrameCallback(this)
			frameCallbackPosted = false
		}
	}

	private fun resetMotion() {
		lastFrameTimeNanos = 0L
		blockedMillis = 0f
		elapsedSinceAttemptMillis = 0f
		resumeAt = 0L
		motion.reset()
	}

	@AssistedFactory
	interface Factory {

		fun create(
			resources: Resources,
			lifecycleOwner: LifecycleOwner,
			listener: ReaderControlDelegate.OnInteractionListener,
		): ScrollTimer
	}
}
