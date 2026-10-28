package org.koitharu.kotatsu.core.db.entity

import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.koitharu.kotatsu.parsers.model.Manga
import org.koitharu.kotatsu.parsers.model.MangaSource

class EntityMappingTest {

	@Test
	fun `empty alternate titles and authors stay empty through database mapping`() {
		val manga = Manga(
			id = 1L,
			title = "Fixture",
			altTitles = emptySet(),
			url = "/fixture",
			publicUrl = "https://fixture.invalid/fixture",
			rating = 0.5f,
			contentRating = null,
			coverUrl = null,
			tags = emptySet(),
			state = null,
			authors = emptySet(),
			source = fixtureSource,
		)

		val entity = manga.toEntity()
		assertNull(entity.altTitles)
		assertNull(entity.authors)
		val restored = entity.toManga(emptySet(), null)
		assertTrue(restored.altTitles.isEmpty())
		assertTrue(restored.authors.isEmpty())
	}

	@Test
	fun `legacy blank database values do not become blank metadata entries`() {
		val restored = MangaEntity(
			id = 1L,
			title = "Fixture",
			altTitles = "",
			url = "/fixture",
			publicUrl = "https://fixture.invalid/fixture",
			rating = 0.5f,
			isNsfw = false,
			contentRating = null,
			coverUrl = "",
			largeCoverUrl = null,
			state = null,
			authors = "",
			source = "FIXTURE",
		).toManga(emptySet(), null)

		assertTrue(restored.altTitles.isEmpty())
		assertTrue(restored.authors.isEmpty())
	}

	private companion object {
		val fixtureSource = object : MangaSource {
			override val name: String = "FIXTURE"
		}
	}
}
