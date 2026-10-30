package org.koitharu.kotatsu.settings.sources

import android.content.SharedPreferences
import android.os.Bundle
import android.view.View
import android.widget.Toast
import androidx.fragment.app.viewModels
import androidx.preference.ListPreference
import androidx.preference.Preference
import androidx.preference.TwoStatePreference
import dagger.hilt.android.AndroidEntryPoint
import org.koitharu.kotatsu.R
import org.koitharu.kotatsu.core.nav.router
import org.koitharu.kotatsu.core.prefs.AppSettings
import org.koitharu.kotatsu.core.prefs.TriStateOption
import org.koitharu.kotatsu.core.security.ChildProtectionWidgetUpdater
import org.koitharu.kotatsu.core.ui.BasePreferenceFragment
import org.koitharu.kotatsu.core.util.ext.getQuantityStringSafe
import org.koitharu.kotatsu.core.util.ext.observe
import org.koitharu.kotatsu.core.util.ext.setDefaultValueCompat
import org.koitharu.kotatsu.explore.data.SourcesSortOrder
import org.koitharu.kotatsu.parsers.util.names
import org.koitharu.kotatsu.settings.protect.ChildProtectionPinActivity

@AndroidEntryPoint
class SourcesSettingsFragment : BasePreferenceFragment(R.string.remote_sources),
	SharedPreferences.OnSharedPreferenceChangeListener {

	private val viewModel by viewModels<SourcesSettingsViewModel>()

	override fun onCreatePreferences(savedInstanceState: Bundle?, rootKey: String?) {
		addPreferencesFromResource(R.xml.pref_sources)
		findPreference<ListPreference>(AppSettings.KEY_SOURCES_ORDER)?.run {
			entryValues = SourcesSortOrder.entries.names()
			entries = SourcesSortOrder.entries.map { context.getString(it.titleResId) }.toTypedArray()
			setDefaultValueCompat(SourcesSortOrder.MANUAL.name)
		}
        findPreference<ListPreference>(AppSettings.KEY_INCOGNITO_NSFW)?.run {
            entryValues = TriStateOption.entries.names()
            setDefaultValueCompat(TriStateOption.ASK.name)
        }
	}

	override fun onViewCreated(view: View, savedInstanceState: Bundle?) {
		super.onViewCreated(view, savedInstanceState)
		findPreference<Preference>(AppSettings.KEY_REMOTE_SOURCES)?.let { pref ->
			viewModel.enabledSourcesCount.observe(viewLifecycleOwner) {
				pref.summary = if (it >= 0) {
					resources.getQuantityStringSafe(R.plurals.items, it, it)
				} else {
					null
				}
			}
		}
		findPreference<Preference>(AppSettings.KEY_SOURCES_CATALOG)?.let { pref ->
			viewModel.availableSourcesCount.observe(viewLifecycleOwner) {
				pref.summary = when {
					it == 0 -> getString(R.string.all_sources_enabled)
					it > 0 -> getString(R.string.available_d, it)
					else -> null
				}
			}
		}
		findPreference<TwoStatePreference>(AppSettings.KEY_HANDLE_LINKS)?.let { pref ->
			viewModel.isLinksEnabled.observe(viewLifecycleOwner) {
				pref.isChecked = it
			}
		}
		findPreference<TwoStatePreference>(AppSettings.KEY_DISABLE_NSFW)?.onPreferenceChangeListener =
			Preference.OnPreferenceChangeListener { _, newValue ->
				onChildProtectionChange(newValue == true)
			}
		findPreference<TwoStatePreference>(AppSettings.KEY_CHILD_PROTECTION_CENSORED_CARDS)
			?.onPreferenceChangeListener = Preference.OnPreferenceChangeListener { _, newValue ->
				if (newValue == true) {
					if (settings.childProtectionPin == null) {
						Toast.makeText(
							requireContext(),
							R.string.child_protection_create_pin_first,
							Toast.LENGTH_SHORT,
						).show()
						startActivity(ChildProtectionPinActivity.setupIntent(requireContext()))
					} else {
						startActivity(ChildProtectionPinActivity.showCensoredCardsIntent(requireContext()))
					}
					false
				} else {
					true
				}
			}
		updateEnableAllDependencies()
		syncChildProtectionPreferences()
		settings.subscribe(this)
	}

	override fun onResume() {
		super.onResume()
		// PIN actions deliberately reject the original switch click. Re-read the committed
		// values when the PIN screen returns so the preference UI cannot retain that old state.
		syncChildProtectionPreferences()
	}

	override fun onDestroyView() {
		settings.unsubscribe(this)
		super.onDestroyView()
	}

	override fun onPreferenceTreeClick(preference: Preference): Boolean = when (preference.key) {
		AppSettings.KEY_SOURCES_CATALOG -> {
			router.openSourcesCatalog()
			true
		}

		AppSettings.KEY_SOURCE_HEALTH -> {
			router.openSourceHealth()
			true
		}

		AppSettings.KEY_HANDLE_LINKS -> {
			viewModel.setLinksEnabled((preference as TwoStatePreference).isChecked)
			true
		}

		else -> super.onPreferenceTreeClick(preference)
	}

	override fun onSharedPreferenceChanged(sharedPreferences: SharedPreferences?, key: String?) {
		when (key) {
			AppSettings.KEY_SOURCES_ENABLED_ALL -> updateEnableAllDependencies()
			AppSettings.KEY_DISABLE_NSFW,
			AppSettings.KEY_CHILD_PROTECTION_CENSORED_CARDS -> {
				syncChildProtectionPreferences()
				ChildProtectionWidgetUpdater.refresh(
					requireContext(),
					protectionEnabled = settings.isNsfwContentDisabled,
				)
			}
		}
	}

	private fun updateEnableAllDependencies() {
		findPreference<Preference>(AppSettings.KEY_SOURCES_CATALOG)?.isEnabled = !settings.isAllSourcesEnabled
	}

	private fun syncChildProtectionPreferences() {
		findPreference<TwoStatePreference>(AppSettings.KEY_DISABLE_NSFW)?.isChecked =
			settings.isNsfwContentDisabled
		findPreference<TwoStatePreference>(AppSettings.KEY_CHILD_PROTECTION_CENSORED_CARDS)?.isChecked =
			settings.isChildProtectionCensoredCardsEnabled
	}

	private fun onChildProtectionChange(enable: Boolean): Boolean {
		if (enable) {
			return if (settings.childProtectionPin == null) {
				startActivity(ChildProtectionPinActivity.setupIntent(requireContext()))
				false
			} else {
				settings.isNsfwContentDisabled = true
				ChildProtectionWidgetUpdater.refresh(requireContext(), protectionEnabled = true)
				syncChildProtectionPreferences()
				false
			}
		}
		if (settings.childProtectionPin == null) {
			Toast.makeText(requireContext(), R.string.child_protection_create_pin_first, Toast.LENGTH_SHORT).show()
			startActivity(ChildProtectionPinActivity.setupIntent(requireContext()))
		} else {
			startActivity(ChildProtectionPinActivity.disableIntent(requireContext()))
		}
		return false
	}
}
