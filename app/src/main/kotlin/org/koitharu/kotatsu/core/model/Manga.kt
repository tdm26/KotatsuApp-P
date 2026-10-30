package org.koitharu.kotatsu.core.model

import android.content.res.Resources
import android.net.Uri
import android.text.SpannableStringBuilder
import androidx.annotation.DrawableRes
import androidx.annotation.StringRes
import androidx.collection.MutableObjectIntMap
import androidx.core.net.toUri
import androidx.core.os.LocaleListCompat
import androidx.core.text.buildSpannedString
import androidx.core.text.strikeThrough
import org.koitharu.kotatsu.R
import org.koitharu.kotatsu.core.ui.model.MangaOverride
import org.koitharu.kotatsu.core.util.ext.iterator
import org.koitharu.kotatsu.details.ui.model.ChapterListItem
import org.koitharu.kotatsu.parsers.model.ContentRating
import org.koitharu.kotatsu.parsers.model.Demographic
import org.koitharu.kotatsu.parsers.model.Manga
import org.koitharu.kotatsu.parsers.model.MangaChapter
import org.koitharu.kotatsu.parsers.model.MangaListFilter
import org.koitharu.kotatsu.parsers.model.MangaState
import org.koitharu.kotatsu.parsers.util.findById
import org.koitharu.kotatsu.parsers.util.ifNullOrEmpty
import org.koitharu.kotatsu.parsers.util.mapToSet
import com.google.android.material.R as materialR

@JvmName("mangaIds")
fun Collection<Manga>.ids() = mapToSet { it.id }

fun Collection<Manga>.distinctById() = distinctBy { it.id }

@JvmName("chaptersIds")
fun Collection<MangaChapter>.ids() = mapToSet { it.id }

fun Collection<ChapterListItem>.countChaptersByBranch(): Int {
	if (size <= 1) {
		return size
	}
	val acc = MutableObjectIntMap<String?>()
	for (item in this) {
		val branch = item.chapter.branch
		acc[branch] = acc.getOrDefault(branch, 0) + 1
	}
	var max = 0
	acc.forEachValue { x -> if (x > max) max = x }
	return max
}

@get:StringRes
val MangaState.titleResId: Int
	get() = when (this) {
		MangaState.ONGOING -> R.string.state_ongoing
		MangaState.FINISHED -> R.string.state_finished
		MangaState.ABANDONED -> R.string.state_abandoned
		MangaState.PAUSED -> R.string.state_paused
		MangaState.UPCOMING -> R.string.state_upcoming
		MangaState.RESTRICTED -> R.string.unavailable
	}

@get:DrawableRes
val MangaState.iconResId: Int
	get() = when (this) {
		MangaState.ONGOING -> R.drawable.ic_play
		MangaState.FINISHED -> R.drawable.ic_state_finished
		MangaState.ABANDONED -> R.drawable.ic_state_abandoned
		MangaState.PAUSED -> R.drawable.ic_action_pause
		MangaState.UPCOMING -> materialR.drawable.ic_clock_black_24dp
		MangaState.RESTRICTED -> R.drawable.ic_disable
	}

@get:StringRes
val ContentRating.titleResId: Int
	get() = when (this) {
		ContentRating.SAFE -> R.string.rating_safe
		ContentRating.SUGGESTIVE -> R.string.rating_suggestive
		ContentRating.ADULT -> R.string.rating_adult
	}

@get:StringRes
val Demographic.titleResId: Int
	get() = when (this) {
		Demographic.SHOUNEN -> R.string.demographic_shounen
		Demographic.SHOUJO -> R.string.demographic_shoujo
		Demographic.SEINEN -> R.string.demographic_seinen
		Demographic.JOSEI -> R.string.demographic_josei
		Demographic.KODOMO -> R.string.demographic_kodomo
		Demographic.NONE -> R.string.none
	}

fun Manga.getPreferredBranch(history: MangaHistory?): String? {
	val ch = chapters
	if (ch.isNullOrEmpty()) {
		return null
	}
	if (history != null) {
		val currentChapter = ch.findById(history.chapterId)
		if (currentChapter != null) {
			return currentChapter.branch
		}
	}
	val groups = ch.groupBy { it.branch }
	if (groups.size == 1) {
		return groups.keys.first()
	}
	for (locale in LocaleListCompat.getAdjustedDefault()) {
		val displayLanguage = locale.getDisplayLanguage(locale)
		val displayName = locale.getDisplayName(locale)
		val candidates = HashMap<String?, List<MangaChapter>>(3)
		for (branch in groups.keys) {
			if (branch != null && (
					branch.contains(displayLanguage, ignoreCase = true) ||
						branch.contains(displayName, ignoreCase = true)
					)
			) {
				candidates[branch] = groups[branch] ?: continue
			}
		}
		if (candidates.isNotEmpty()) {
			return candidates.maxBy { it.value.size }.key
		}
	}
	return groups.maxByOrNull { it.value.size }?.key
}

val Manga.isLocal: Boolean
	get() = source == LocalMangaSource

val Manga.isBroken: Boolean
	get() = source == UnknownMangaSource

val Manga.appUrl: Uri
	get() = "https://kotatsu.app/manga".toUri()
		.buildUpon()
		.appendQueryParameter("source", source.name)
		.appendQueryParameter("name", title)
		.appendQueryParameter("url", url)
		.build()

fun Manga.chaptersCount(): Int {
	if (chapters.isNullOrEmpty()) {
		return 0
	}
	val counters = MutableObjectIntMap<String?>()
	var max = 0
	chapters?.forEach { x ->
		val c = counters.getOrDefault(x.branch, 0) + 1
		counters[x.branch] = c
		if (max < c) {
			max = c
		}
	}
	return max
}

fun Manga.isNsfw(): Boolean =
	contentRating == ContentRating.ADULT ||
		source.isNsfw() ||
		tags.any { it.title.isAdultContentTag() } ||
		title.hasAdultContentMarker() ||
		altTitles.any(String::hasAdultContentMarker) ||
		description?.hasAdultContentDescriptionMarker() == true

fun Manga.needsChildProtectionDetails(): Boolean =
	contentRating == null && description.isNullOrBlank()

fun Manga.hasChildProtectionEvidence(): Boolean =
	source.isNsfw() || contentRating != null || !description.isNullOrBlank()

internal fun String.isAdultContentTag(): Boolean {
	val normalized = lowercase()
		.replace(Regex("[^a-z0-9+]+"), " ")
		.trim()
	return normalized in ADULT_CONTENT_TAGS ||
		normalized.startsWith("adult ") ||
		normalized.endsWith(" adult") ||
		Regex("(^| )18\\+?( |$)").containsMatchIn(normalized)
}

internal fun String.hasAdultContentMarker(): Boolean {
	val normalized = lowercase()
	return ADULT_TITLE_MARKERS.any(normalized::contains) ||
		ADULT_TITLE_MARKER_REGEX.containsMatchIn(normalized)
}

internal fun String.hasAdultContentDescriptionMarker(): Boolean =
	ADULT_DESCRIPTION_MARKER_REGEX.containsMatchIn(lowercase())

private val ADULT_CONTENT_TAGS = setOf(
	"18+",
	"18 plus",
	"adult",
	"adult content",
	"adults only",
	"bdsm",
	"bukkake",
	"ecchi",
	"erotic",
	"erotica",
	"explicit",
	"explicit sex",
	"futanari",
	"gang rape",
	"gangbang",
	"hentai",
	"incest",
	"lolicon",
	"mature",
	"mature content",
	"molestation",
	"necrophilia",
	"netorare",
	"non consensual",
	"nsfw",
	"ntr",
	"porn",
	"pornhwa",
	"pornographic",
	"prostitution",
	"r 18",
	"r18",
	"rape",
	"sexual content",
	"sexual violence",
	"shotacon",
	"smut",
	"uncensored",
)

private val ADULT_TITLE_MARKERS = setOf(
	"[18+]",
	"(18+)",
	"{18+}",
	"[adult]",
	"(adult)",
	"[hentai]",
	"(hentai)",
)

private val ADULT_TITLE_MARKER_REGEX = Regex(
	"(^|[^a-z0-9])(?:18\\+|r[ -]?18|nsfw|adults? only|uncensored)(?=$|[^a-z0-9])",
)

private val ADULT_DESCRIPTION_MARKER_REGEX = Regex(
	"(?:" +
		"\\b(?:sex|sexual|sexy|erotic|erotica|hentai|porn|pornographic|pornography|bdsm|rape|incest|" +
		"intercourse|nudity|nude|prostitute|prostitution|smut)\\b|" +
		"\\b(?:sexo|sexual|er[oó]tico|er[oó]tica|pornograf[ií]a|violaci[oó]n|incesto|desnudez|prostituci[oó]n)\\b|" +
		"\\b(?:sexuel|sexuelle|[eé]rotique|pornographie|viol|inceste|nudit[eé]|prostitution)\\b|" +
		"\\b(?:sexuell|erotisch|pornograf|vergewaltig|inzest|prostitution)\\w*\\b|" +
		"\\b(?:sessuale|erotico|erotica|pornografia|stupro|incesto|nudit[aà]|prostituzione)\\b|" +
		"\\b(?:seksual|erotis|pornografi|pemerkosaan|inses|prostitusi)\\w*\\b|" +
		"\\b(?:cinsel|erotik|pornografi|tecavuz|ensest|fuhus)\\w*\\b|" +
		"(?:成人向け|性的|エロ|ポルノ|レイプ|近親相姦|성인물|성적인|에로|포르노|강간|근친|" +
		"色情|性爱|性愛|强奸|強姦|乱伦|亂倫|tình dục|khiêu dâm|cưỡng hiếp|loạn luân)" +
		")",
)

fun MangaListFilter.getSummary() = buildSpannedString {
	if (!query.isNullOrEmpty()) {
		append(query)
		if (tags.isNotEmpty() || tagsExclude.isNotEmpty()) {
			append(' ')
			append('(')
			appendTagsSummary(this@getSummary)
			append(')')
		}
	} else {
		appendTagsSummary(this@getSummary)
	}
}

private fun SpannableStringBuilder.appendTagsSummary(filter: MangaListFilter) {
	var isFirst = true
	val separator = ", "
	for (tag in filter.tags) {
		if (isFirst) {
			isFirst = false
		} else {
			append(separator)
		}
		append(tag.title)
	}
	for (tag in filter.tagsExclude) {
		if (isFirst) {
			isFirst = false
		} else {
			append(separator)
		}
		strikeThrough {
			append(tag.title)
		}
	}
}

fun MangaChapter.getLocalizedTitle(resources: Resources, index: Int = -1): String {
	title?.let {
		if (it.isNotBlank()) {
			return it
		}
	}
	val num = numberString()
	val vol = volumeString()
	return when {
		num != null && vol != null -> resources.getString(R.string.chapter_volume_number, vol, num)
		num != null -> resources.getString(R.string.chapter_number, num)
		index > 0 -> resources.getString(
			R.string.chapters_time_pattern,
			resources.getString(R.string.unnamed_chapter),
			index.toString(),
		)

		else -> resources.getString(R.string.unnamed_chapter)
	}
}

fun Manga.withOverride(override: MangaOverride?) = if (override != null) {
	copy(
		title = override.title.ifNullOrEmpty { title },
		coverUrl = override.coverUrl.ifNullOrEmpty { coverUrl },
		largeCoverUrl = override.coverUrl.ifNullOrEmpty { largeCoverUrl },
		contentRating = override.contentRating ?: contentRating,
	)
} else {
	this
}
