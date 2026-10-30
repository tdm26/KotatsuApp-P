package org.koitharu.kotatsu.backups.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test
import org.koitharu.kotatsu.core.prefs.AppSettings

class ChildProtectionBackupSettingsTest {

	@Test
	fun `backup and restore cannot replace child protection state`() {
		assertEquals("child_protection_censored_feed", AppSettings.KEY_CHILD_PROTECTION_CENSORED_CARDS)
		val sanitized = mapOf(
			"theme" to "dark",
			AppSettings.KEY_DISABLE_NSFW to false,
			AppSettings.KEY_CHILD_PROTECTION_PIN to "pin-hash",
			AppSettings.KEY_CHILD_PROTECTION_CENSORED_CARDS to true,
		).withoutChildProtectionSettings()

		assertEquals("dark", sanitized["theme"])
		assertFalse(AppSettings.KEY_DISABLE_NSFW in sanitized)
		assertFalse(AppSettings.KEY_CHILD_PROTECTION_PIN in sanitized)
		assertFalse(AppSettings.KEY_CHILD_PROTECTION_CENSORED_CARDS in sanitized)
	}
}
