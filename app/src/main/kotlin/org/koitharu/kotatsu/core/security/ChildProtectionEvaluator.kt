package org.koitharu.kotatsu.core.security

import dagger.Reusable
import org.koitharu.kotatsu.core.model.isNsfw
import org.koitharu.kotatsu.core.model.withOverride
import org.koitharu.kotatsu.core.parser.MangaDataRepository
import org.koitharu.kotatsu.core.prefs.AppSettings
import org.koitharu.kotatsu.core.ui.model.MangaOverride
import org.koitharu.kotatsu.parsers.model.Manga
import javax.inject.Inject

@Reusable
class ChildProtectionEvaluator @Inject constructor(
	private val settings: AppSettings,
	private val dataRepository: MangaDataRepository,
) {

	suspend fun isBlocked(manga: Manga): Boolean =
		isBlocked(manga, dataRepository.getOverride(manga.id))

	fun isBlocked(manga: Manga, override: MangaOverride?): Boolean =
		ChildProtectionPolicy.shouldBlockOpen(
			isEnabled = settings.isNsfwContentDisabled,
			isAdult = manga.withOverride(override).isNsfw(),
		)

	suspend fun isVisible(manga: Manga): Boolean = !isBlocked(manga)
}
