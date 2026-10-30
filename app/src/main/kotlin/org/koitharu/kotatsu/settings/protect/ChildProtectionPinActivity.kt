package org.koitharu.kotatsu.settings.protect

import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.text.Editable
import android.text.InputFilter
import android.view.KeyEvent
import android.view.View
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.widget.TextView
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.isGone
import androidx.lifecycle.lifecycleScope
import dagger.hilt.android.AndroidEntryPoint
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.koitharu.kotatsu.R
import org.koitharu.kotatsu.core.prefs.AppSettings
import org.koitharu.kotatsu.core.security.ChildProtectionPin
import org.koitharu.kotatsu.core.security.ChildProtectionWidgetUpdater
import org.koitharu.kotatsu.core.ui.BaseActivity
import org.koitharu.kotatsu.core.ui.util.DefaultTextWatcher
import org.koitharu.kotatsu.core.util.ext.consumeAllSystemBarsInsets
import org.koitharu.kotatsu.core.util.ext.systemBarsInsets
import org.koitharu.kotatsu.databinding.ActivitySetupProtectBinding
import javax.inject.Inject

@AndroidEntryPoint
class ChildProtectionPinActivity :
	BaseActivity<ActivitySetupProtectBinding>(),
	DefaultTextWatcher,
	View.OnClickListener,
	TextView.OnEditorActionListener {

	@Inject
	lateinit var settings: AppSettings

	private var firstPin: String? = null
	private val action: Int
		get() = intent.getIntExtra(EXTRA_ACTION, ACTION_SETUP)
	private val isVerificationMode: Boolean
		get() = action != ACTION_SETUP

	override fun onCreate(savedInstanceState: Bundle?) {
		super.onCreate(savedInstanceState)
		window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
		setContentView(ActivitySetupProtectBinding.inflate(layoutInflater))
		viewBinding.switchBiometric.isGone = true
		viewBinding.editPassword.inputType =
			EditorInfo.TYPE_CLASS_NUMBER or EditorInfo.TYPE_NUMBER_VARIATION_PASSWORD
		viewBinding.editPassword.filters = arrayOf(InputFilter.LengthFilter(MAX_PIN_LENGTH))
		viewBinding.editPassword.addTextChangedListener(this)
		viewBinding.editPassword.setOnEditorActionListener(this)
		viewBinding.buttonNext.setOnClickListener(this)
		viewBinding.buttonCancel.setOnClickListener(this)
		viewBinding.textViewTitle.setText(R.string.child_protection_title)
		viewBinding.textViewSubtitle.setText(
			if (isVerificationMode) R.string.child_protection_enter_pin else R.string.child_protection_setup_subtitle,
		)
		updateStep()
	}

	override fun onApplyWindowInsets(v: View, insets: WindowInsetsCompat): WindowInsetsCompat {
		val barsInsets = insets.systemBarsInsets
		val basePadding = resources.getDimensionPixelOffset(R.dimen.screen_padding)
		viewBinding.root.setPadding(
			barsInsets.left + basePadding,
			barsInsets.top + basePadding,
			barsInsets.right + basePadding,
			barsInsets.bottom + basePadding,
		)
		return insets.consumeAllSystemBarsInsets()
	}

	override fun onClick(v: View) {
		when (v.id) {
			R.id.button_cancel -> finish()
			R.id.button_next -> submitPin(viewBinding.editPassword.text?.toString().orEmpty())
		}
	}

	override fun onEditorAction(v: TextView?, actionId: Int, event: KeyEvent?): Boolean {
		return if (actionId == EditorInfo.IME_ACTION_DONE && viewBinding.buttonNext.isEnabled) {
			viewBinding.buttonNext.performClick()
			true
		} else {
			false
		}
	}

	override fun afterTextChanged(s: Editable?) {
		viewBinding.layoutPassword.error = null
		viewBinding.buttonNext.isEnabled = ChildProtectionPin.isValidFormat(s?.toString().orEmpty())
	}

	private fun submitPin(pin: String) {
		if (!ChildProtectionPin.isValidFormat(pin)) {
			return
		}
		if (isVerificationMode) {
			verifyAndApply(pin)
			return
		}
		val pending = firstPin
		if (pending == null) {
			firstPin = pin
			viewBinding.editPassword.text?.clear()
			updateStep()
		} else if (pending == pin) {
			viewBinding.layoutPassword.isEnabled = false
			lifecycleScope.launch {
				val encoded = withContext(Dispatchers.Default) { ChildProtectionPin.create(pin) }
				settings.childProtectionPin = encoded
				settings.isNsfwContentDisabled = true
				ChildProtectionWidgetUpdater.refresh(this@ChildProtectionPinActivity, protectionEnabled = true)
				finishAfterTransition()
			}
		} else {
			viewBinding.layoutPassword.error = getString(R.string.passwords_mismatch)
			viewBinding.editPassword.text?.clear()
		}
	}

	private fun verifyAndApply(pin: String) {
		viewBinding.layoutPassword.isEnabled = false
		viewBinding.buttonNext.isEnabled = false
		lifecycleScope.launch {
			val isValid = withContext(Dispatchers.Default) {
				ChildProtectionPin.verify(pin, settings.childProtectionPin)
			}
			if (isValid) {
				when (action) {
					ACTION_DISABLE -> {
						settings.isNsfwContentDisabled = false
						ChildProtectionWidgetUpdater.refresh(this@ChildProtectionPinActivity, protectionEnabled = false)
					}
					ACTION_SHOW_CENSORED_CARDS -> {
						settings.isChildProtectionCensoredCardsEnabled = true
						ChildProtectionWidgetUpdater.refresh(this@ChildProtectionPinActivity, protectionEnabled = true)
					}
				}
				finishAfterTransition()
			} else {
				delay(WRONG_PIN_DELAY_MS)
				viewBinding.layoutPassword.isEnabled = true
				viewBinding.layoutPassword.error = getString(R.string.wrong_password)
				viewBinding.editPassword.text?.clear()
			}
		}
	}

	private fun updateStep() {
		val isConfirmation = !isVerificationMode && firstPin != null
		viewBinding.buttonCancel.isGone = isConfirmation
		viewBinding.layoutPassword.helperText = getString(
			if (isConfirmation) R.string.child_protection_repeat_pin else R.string.child_protection_pin_hint,
		)
		viewBinding.buttonNext.setText(
			if (isVerificationMode || isConfirmation) R.string.confirm else R.string.next,
		)
	}

	companion object {

		private const val EXTRA_ACTION = "action"
		private const val ACTION_SETUP = 0
		private const val ACTION_DISABLE = 1
		private const val ACTION_SHOW_CENSORED_CARDS = 2
		private const val MAX_PIN_LENGTH = 8
		private const val WRONG_PIN_DELAY_MS = 1_000L

		fun setupIntent(context: Context): Intent = Intent(context, ChildProtectionPinActivity::class.java)

		fun disableIntent(context: Context): Intent = setupIntent(context).putExtra(EXTRA_ACTION, ACTION_DISABLE)

		fun showCensoredCardsIntent(context: Context): Intent =
			setupIntent(context).putExtra(EXTRA_ACTION, ACTION_SHOW_CENSORED_CARDS)
	}
}
