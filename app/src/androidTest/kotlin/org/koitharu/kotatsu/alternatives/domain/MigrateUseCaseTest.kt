package org.koitharu.kotatsu.alternatives.domain

import androidx.test.ext.junit.runners.AndroidJUnit4
import dagger.hilt.android.testing.HiltAndroidRule
import dagger.hilt.android.testing.HiltAndroidTest
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.koitharu.kotatsu.SampleData
import org.koitharu.kotatsu.bookmarks.domain.Bookmark
import org.koitharu.kotatsu.bookmarks.domain.BookmarksRepository
import org.koitharu.kotatsu.core.db.MangaDatabase
import org.koitharu.kotatsu.core.parser.MangaDataRepository
import org.koitharu.kotatsu.favourites.domain.FavouritesRepository
import org.koitharu.kotatsu.history.data.HistoryRepository
import java.time.Instant
import javax.inject.Inject

@HiltAndroidTest
@RunWith(AndroidJUnit4::class)
class MigrateUseCaseTest {

	@get:Rule
	var hiltRule = HiltAndroidRule(this)

	@Inject
	lateinit var migrateUseCase: MigrateUseCase

	@Inject
	lateinit var mangaDataRepository: MangaDataRepository

	@Inject
	lateinit var favouritesRepository: FavouritesRepository

	@Inject
	lateinit var historyRepository: HistoryRepository

	@Inject
	lateinit var bookmarksRepository: BookmarksRepository

	@Inject
	lateinit var database: MangaDatabase

	@Before
	fun setUp() {
		hiltRule.inject()
		database.clearAllTables()
	}

	@Test
	fun migrateStoredDataPreservesLibraryProgressAndBookmarks() = runTest {
		val oldManga = SampleData.mangaDetails
		val oldChapters = checkNotNull(oldManga.chapters)
		val newChapters = oldChapters.mapIndexed { index, chapter ->
			chapter.copy(
				id = chapter.id + 10_000L + index,
				url = chapter.url + "-replacement",
			)
		}
		val newManga = oldManga.copy(
			id = oldManga.id + 1_000L,
			title = oldManga.title + " replacement",
			url = oldManga.url + "-replacement",
			publicUrl = oldManga.publicUrl + "-replacement",
			chapters = newChapters,
		)
		val category = favouritesRepository.createCategory(
			title = SampleData.favouriteCategory.title,
			sortOrder = SampleData.favouriteCategory.order,
			isTrackerEnabled = SampleData.favouriteCategory.isTrackingEnabled,
			isVisibleOnShelf = SampleData.favouriteCategory.isVisibleInLibrary,
		)
		favouritesRepository.addToCategory(category.id, listOf(oldManga))
		historyRepository.addOrUpdate(
			manga = oldManga,
			chapterId = oldChapters[2].id,
			page = 3,
			scroll = 40,
			percent = 0.2f,
			force = false,
		)
		val createdAt = Instant.ofEpochMilli(1_700_000_000_000L)
		bookmarksRepository.addBookmark(
			Bookmark(
				manga = oldManga,
				pageId = 7_001L,
				chapterId = oldChapters[2].id,
				page = 4,
				scroll = 12,
				imageUrl = "https://fixture.invalid/page-4.jpg",
				createdAt = createdAt,
				percent = 0.4f,
			),
		)
		bookmarksRepository.addBookmark(
			Bookmark(
				manga = oldManga,
				pageId = 7_002L,
				chapterId = Long.MAX_VALUE,
				page = 1,
				scroll = 0,
				imageUrl = "https://fixture.invalid/unmappable.jpg",
				createdAt = createdAt,
				percent = 0.1f,
			),
		)
		mangaDataRepository.storeManga(newManga, replaceExisting = true)
		val oldHistory = checkNotNull(database.getHistoryDao().find(oldManga.id))

		migrateUseCase.migrateStoredData(oldManga, newManga)

		assertFalse(favouritesRepository.isFavorite(oldManga.id))
		assertTrue(favouritesRepository.isFavorite(newManga.id))
		assertEquals(setOf(category.id), favouritesRepository.getCategoriesIds(newManga.id))
		assertNull(database.getHistoryDao().find(oldManga.id))
		val newHistory = checkNotNull(database.getHistoryDao().find(newManga.id))
		assertEquals(newChapters[2].id, newHistory.chapterId)
		assertEquals(oldHistory.page, newHistory.page)
		assertEquals(oldHistory.scroll, newHistory.scroll, 0f)
		assertEquals(oldHistory.percent, newHistory.percent, 0f)
		assertEquals(oldHistory.createdAt, newHistory.createdAt)
		assertEquals(oldHistory.updatedAt, newHistory.updatedAt)

		val migratedBookmark = database.getBookmarksDao().findByManga(newManga.id).single()
		assertEquals(7_001L, migratedBookmark.pageId)
		assertEquals(newChapters[2].id, migratedBookmark.chapterId)
		assertEquals(4, migratedBookmark.page)
		assertEquals(12, migratedBookmark.scroll)
		assertEquals("https://fixture.invalid/page-4.jpg", migratedBookmark.imageUrl)
		assertEquals(createdAt.toEpochMilli(), migratedBookmark.createdAt)
		assertEquals(0.4f, migratedBookmark.percent, 0f)

		val retainedBookmark = database.getBookmarksDao().findByManga(oldManga.id).single()
		assertEquals(7_002L, retainedBookmark.pageId)
		assertEquals(Long.MAX_VALUE, retainedBookmark.chapterId)
	}
}
