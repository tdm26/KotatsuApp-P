package org.koitharu.kotatsu.explore.data

import org.junit.Assert.assertEquals
import org.junit.Test
import org.koitharu.kotatsu.core.model.isNsfw
import org.koitharu.kotatsu.parsers.model.MangaParserSource
import org.koitharu.kotatsu.sourcehealth.domain.SourceEligibilityPolicy
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthRecord
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthStatus

class SourceDiscoveryFilterTest {

	private val eligibilityPolicy = SourceEligibilityPolicy()

	@Test
	fun `health override cannot bypass independent nsfw setting`() {
		val nsfw = MangaParserSource.entries.first { it.isNsfw() && !it.isBroken }
		val safe = MangaParserSource.entries.first { !it.isNsfw() && !it.isBroken }
		val sources = mutableListOf(nsfw, safe)

		sources.filterForDiscovery(
			skipNsfwSources = true,
			locale = null,
			health = mapOf(nsfw.name to record(nsfw, SourceHealthStatus.WORKING)),
			includeUnavailable = true,
			eligibilityPolicy = eligibilityPolicy,
		)

		assertEquals(listOf(safe), sources)
	}

	@Test
	fun `health filtering and locale filtering remain independent`() {
		val first = MangaParserSource.entries.first { it.locale.isNotEmpty() && !it.isBroken }
		val otherLocale = MangaParserSource.entries.first { it.locale != first.locale && !it.isBroken }
		val sameLocale = MangaParserSource.entries.first {
			it != first && it.locale == first.locale && !it.isBroken
		}
		val sources = mutableListOf(first, otherLocale, sameLocale)

		sources.filterForDiscovery(
			skipNsfwSources = false,
			locale = first.locale,
			health = mapOf(first.name to record(first, SourceHealthStatus.CONFIRMED_UNAVAILABLE)),
			includeUnavailable = false,
			eligibilityPolicy = eligibilityPolicy,
		)

		assertEquals(listOf(sameLocale), sources)
	}

	@Test
	fun `show unavailable changes only health filtering`() {
		val nsfw = MangaParserSource.entries.first { it.isNsfw() && it.locale.isNotEmpty() && !it.isBroken }
		val locale = nsfw.locale
		val matchingSafe = MangaParserSource.entries.first {
			!it.isNsfw() && it.locale == locale && !it.isBroken
		}
		val otherLocale = MangaParserSource.entries.first {
			!it.isNsfw() && it.locale != locale && !it.isBroken
		}
		val sources = mutableListOf(nsfw, matchingSafe, otherLocale)

		sources.filterForDiscovery(
			skipNsfwSources = true,
			locale = locale,
			health = mapOf(matchingSafe.name to record(matchingSafe, SourceHealthStatus.CONFIRMED_UNAVAILABLE)),
			includeUnavailable = true,
			eligibilityPolicy = eligibilityPolicy,
		)

		assertEquals(listOf(matchingSafe), sources)
	}

	private fun record(source: MangaParserSource, status: SourceHealthStatus) = SourceHealthRecord(
		sourceId = source.name,
		status = status,
	)
}
