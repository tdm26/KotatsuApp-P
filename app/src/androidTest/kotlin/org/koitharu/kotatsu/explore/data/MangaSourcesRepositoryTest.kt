package org.koitharu.kotatsu.explore.data

import androidx.test.ext.junit.runners.AndroidJUnit4
import dagger.hilt.android.testing.HiltAndroidRule
import dagger.hilt.android.testing.HiltAndroidTest
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.koitharu.kotatsu.BuildConfig
import org.koitharu.kotatsu.SampleData
import org.koitharu.kotatsu.bookmarks.domain.Bookmark
import org.koitharu.kotatsu.bookmarks.domain.BookmarksRepository
import org.koitharu.kotatsu.core.db.MangaDatabase
import org.koitharu.kotatsu.core.db.entity.MangaSourceEntity
import org.koitharu.kotatsu.core.prefs.AppSettings
import org.koitharu.kotatsu.favourites.domain.FavouritesRepository
import org.koitharu.kotatsu.history.data.HistoryRepository
import org.koitharu.kotatsu.list.domain.ListSortOrder
import org.koitharu.kotatsu.parsers.model.MangaParserSource
import org.koitharu.kotatsu.parsers.network.CloudFlareHelper
import org.koitharu.kotatsu.sourcehealth.data.SourceHealthRepository
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthStatus
import org.koitharu.kotatsu.sourcehealth.domain.SourceOperation
import org.koitharu.kotatsu.sourcehealth.domain.SourceProbeEvidence
import org.koitharu.kotatsu.sourcehealth.domain.SourceProbeOutcome
import java.time.Instant
import javax.inject.Inject

@HiltAndroidTest
@RunWith(AndroidJUnit4::class)
class MangaSourcesRepositoryTest {

	@get:Rule
	var hiltRule = HiltAndroidRule(this)

	@Inject
	lateinit var sourcesRepository: MangaSourcesRepository

	@Inject
	lateinit var healthRepository: SourceHealthRepository

	@Inject
	lateinit var favouritesRepository: FavouritesRepository

	@Inject
	lateinit var historyRepository: HistoryRepository

	@Inject
	lateinit var bookmarksRepository: BookmarksRepository

	@Inject
	lateinit var settings: AppSettings

	@Inject
	lateinit var database: MangaDatabase

	@Before
	fun setUp() {
		hiltRule.inject()
		database.clearAllTables()
		settings.isAllSourcesEnabled = false
		settings.isNsfwContentDisabled = false
		settings.sourcesSortOrder = SourcesSortOrder.MANUAL
	}

	@Test
	fun confirmedShutdownHidesWithoutMutatingUserDataAndRecoveryRestoresIt() = runTest {
		val manga = SampleData.mangaDetails
		val source = MangaParserSource.READMANGA_RU
		assertEquals(source, manga.source)
		val sourceEntity = MangaSourceEntity(
			source = source.name,
			isEnabled = true,
			sortKey = 17,
			addedIn = BuildConfig.VERSION_CODE - 1,
			lastUsedAt = 1_700_000_000_000L,
			isPinned = true,
			cfState = CloudFlareHelper.PROTECTION_CAPTCHA,
		)
		database.getSourcesDao().upsert(sourceEntity)
		val category = favouritesRepository.createCategory(
			title = "Shutdown preservation fixture",
			sortOrder = ListSortOrder.LAST_READ,
			isTrackerEnabled = false,
			isVisibleOnShelf = true,
		)
		favouritesRepository.addToCategory(category.id, listOf(manga))
		val chapter = checkNotNull(manga.chapters)[2]
		historyRepository.addOrUpdate(
			manga = manga,
			chapterId = chapter.id,
			page = 5,
			scroll = 24,
			percent = 0.5f,
			force = false,
		)
		bookmarksRepository.addBookmark(
			Bookmark(
				manga = manga,
				pageId = 8_001L,
				chapterId = chapter.id,
				page = 6,
				scroll = 30,
				imageUrl = "https://fixture.invalid/shutdown-page.jpg",
				createdAt = Instant.ofEpochMilli(1_700_000_100_000L),
				percent = 0.6f,
			),
		)
		val originalHistory = checkNotNull(database.getHistoryDao().find(manga.id))

		val unavailable = healthRepository.record(
			SourceProbeEvidence(
				sourceId = source.name,
				operation = SourceOperation.CATALOG,
				outcome = SourceProbeOutcome.PERMANENTLY_UNAVAILABLE,
				removedAtOwnerRequest = true,
				summary = "Deterministic owner-removal fixture",
			),
			now = NOW,
		)
		assertEquals(SourceHealthStatus.CONFIRMED_UNAVAILABLE, unavailable.status)

		assertFalse(sourcesRepository.getEnabledSources().hasSource(source))
		assertTrue(sourcesRepository.getEnabledSources(includeUnavailable = true).hasSource(source))
		assertFalse(sourcesRepository.getPinnedSources().hasSource(source))
		assertTrue(sourcesRepository.getPinnedSources(includeUnavailable = true).hasSource(source))
		assertFalse(querySources(excludeBroken = true).contains(source))
		assertTrue(querySources(excludeBroken = false).contains(source))
		assertUserDataUnchanged(sourceEntity, manga.id, category.id, originalHistory)

		val recovered = healthRepository.record(
			SourceProbeEvidence(
				sourceId = source.name,
				operation = SourceOperation.CATALOG,
				outcome = SourceProbeOutcome.MEANINGFUL_SUCCESS,
				summary = "Deterministic parsed-catalogue fixture",
			),
			now = NOW + 1,
		)
		assertEquals(SourceHealthStatus.WORKING, recovered.status)
		assertTrue(sourcesRepository.getEnabledSources().hasSource(source))
		assertTrue(sourcesRepository.getPinnedSources().hasSource(source))
		assertTrue(querySources(excludeBroken = true).contains(source))
		assertUserDataUnchanged(sourceEntity, manga.id, category.id, originalHistory)
	}

	private suspend fun querySources(excludeBroken: Boolean) = sourcesRepository.queryParserSources(
		isDisabledOnly = false,
		isNewOnly = false,
		excludeBroken = excludeBroken,
		types = emptySet(),
		query = null,
		locale = null,
		sortOrder = SourcesSortOrder.MANUAL,
	)

	private suspend fun assertUserDataUnchanged(
		expectedSource: MangaSourceEntity,
		mangaId: Long,
		categoryId: Long,
		expectedHistory: org.koitharu.kotatsu.history.data.HistoryEntity,
	) {
		val actualSource = database.getSourcesDao().findAll().single { it.source == expectedSource.source }
		assertEquals(expectedSource, actualSource)
		assertTrue(favouritesRepository.isFavorite(mangaId))
		assertEquals(setOf(categoryId), favouritesRepository.getCategoriesIds(mangaId))
		assertEquals(expectedHistory, database.getHistoryDao().find(mangaId))
		val bookmark = database.getBookmarksDao().findByManga(mangaId).single()
		assertEquals(8_001L, bookmark.pageId)
		assertEquals(6, bookmark.page)
		assertEquals(30, bookmark.scroll)
		assertEquals("https://fixture.invalid/shutdown-page.jpg", bookmark.imageUrl)
		assertNotNull(database.getMangaDao().find(mangaId))
	}

	private fun Collection<org.koitharu.kotatsu.parsers.model.MangaSource>.hasSource(
		source: MangaParserSource,
	): Boolean = any { it.name == source.name }

	private companion object {
		const val NOW = 1_800_000_000_000L
	}
}
