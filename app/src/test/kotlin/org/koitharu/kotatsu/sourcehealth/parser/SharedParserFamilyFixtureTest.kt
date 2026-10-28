package org.koitharu.kotatsu.sourcehealth.parser

import kotlinx.coroutines.test.runTest
import okhttp3.CookieJar
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.koitharu.kotatsu.parsers.MangaLoaderContext
import org.koitharu.kotatsu.parsers.bitmap.Bitmap
import org.koitharu.kotatsu.parsers.bitmap.Rect
import org.koitharu.kotatsu.parsers.config.ConfigKey
import org.koitharu.kotatsu.parsers.config.MangaSourceConfig
import org.koitharu.kotatsu.parsers.model.ContentRating
import org.koitharu.kotatsu.parsers.model.MangaListFilter
import org.koitharu.kotatsu.parsers.model.MangaParserSource
import org.koitharu.kotatsu.parsers.model.MangaSource
import org.koitharu.kotatsu.parsers.model.MangaState
import org.koitharu.kotatsu.parsers.model.SortOrder

class SharedParserFamilyFixtureTest {

	@Test
	fun `madara shared selectors parse catalogue details and chapters offline`() = runTest {
		val context = FixtureLoaderContext { request ->
			when (request.url.encodedPath) {
				"/wp-admin/admin-ajax.php" -> fixture("madara-list.html")
				"/manga/fixture-hero/" -> fixture("madara-details.html")
				else -> error("Unexpected Madara fixture request: ${request.method} ${request.url}")
			}
		}
		val parser = context.newParserInstance(MangaParserSource.AQUAMANGA)

		val manga = parser.getList(0, SortOrder.UPDATED, MangaListFilter.EMPTY).single()
		assertEquals("Fixture Hero", manga.title)
		assertEquals("/manga/fixture-hero/", manga.url)
		assertTrue(manga.publicUrl.endsWith("/manga/fixture-hero/"))
		assertEquals("https://cdn.fixture.test/covers/fixture-hero.jpg", manga.coverUrl)
		assertEquals(0.9f, manga.rating)
		assertEquals(setOf("Fixture Author"), manga.authors)
		assertEquals(setOf("action"), manga.tags.mapTo(mutableSetOf()) { it.key })
		assertEquals(MangaState.ONGOING, manga.state)

		val details = parser.getDetails(manga)
		assertEquals("Fixture Hero Full Title", details.title)
		assertTrue(details.description.orEmpty().contains("Stable Madara description"))
		assertEquals(MangaState.ONGOING, details.state)
		assertEquals(ContentRating.SAFE, details.contentRating)
		assertEquals(setOf("fantasy"), details.tags.mapTo(mutableSetOf()) { it.key })
		assertEquals(2, details.chapters?.size)
		assertEquals("Chapter 1", details.chapters?.first()?.title)
		assertEquals("/manga/fixture-hero/chapter-1/?style=list", details.chapters?.first()?.url)
		assertEquals(1f, details.chapters?.first()?.number)
		assertEquals("Chapter 2", details.chapters?.last()?.title)
		assertEquals(2f, details.chapters?.last()?.number)
	}

	@Test
	fun `mangareader shared selectors parse catalogue details chapters and pages offline`() = runTest {
		val context = FixtureLoaderContext { request ->
			when (request.url.encodedPath) {
				"/manga/" -> fixture("mangareader-list.html")
				"/manga" -> fixture("mangareader-tags.html")
				"/manga/reader-fixture/" -> fixture("mangareader-details.html")
				"/manga/reader-fixture/chapter-1/" -> fixture("mangareader-pages.html")
				else -> error("Unexpected MangaReader fixture request: ${request.method} ${request.url}")
			}
		}
		val parser = context.newParserInstance(MangaParserSource.CYPHERSCANS)

		val manga = parser.getList(0, SortOrder.UPDATED, MangaListFilter.EMPTY).single()
		assertEquals("Reader Fixture", manga.title)
		assertEquals("/manga/reader-fixture/", manga.url)
		assertTrue(manga.publicUrl.endsWith("/manga/reader-fixture/"))
		assertEquals("https://cdn.fixture.test/covers/reader-fixture.jpg", manga.coverUrl)
		assertEquals(0.85f, manga.rating)

		val details = parser.getDetails(manga)
		assertEquals("Reader Fixture Full Title", details.title)
		assertEquals("A stable shared-family description.", details.description)
		assertEquals(MangaState.ONGOING, details.state)
		assertEquals(setOf("Reader Author"), details.authors)
		assertEquals(setOf("action"), details.tags.mapTo(mutableSetOf()) { it.key })
		assertEquals(ContentRating.SAFE, details.contentRating)
		assertEquals(2, details.chapters?.size)
		assertEquals("Chapter 1", details.chapters?.first()?.title)
		assertEquals(1f, details.chapters?.first()?.number)

		val pages = parser.getPages(details.chapters.orEmpty().first())
		assertEquals(2, pages.size)
		assertEquals("https://cdn.fixture.test/pages/reader-fixture-1.jpg", pages.first().url)
		assertEquals("https://cdn.fixture.test/pages/reader-fixture-2.jpg", pages.last().url)
	}

	@Test
	fun `grouple redesigned details parse description tags people and chapters offline`() = runTest {
		val context = FixtureLoaderContext { request ->
			when (request.url.encodedPath) {
				"/list" -> fixture("grouple-list.html")
				"/grouple-fixture" -> fixture("grouple-details.html")
				else -> error("Unexpected Grouple fixture request: ${request.method} ${request.url}")
			}
		}
		val parser = context.newParserInstance(MangaParserSource.READMANGA_RU)

		val manga = parser.getList(0, SortOrder.UPDATED, MangaListFilter.EMPTY).single()
		assertEquals("Grouple Fixture", manga.title)
		assertEquals("/grouple-fixture", manga.url)

		val details = parser.getDetails(manga)
		assertEquals("Grouple Fixture", details.title)
		assertTrue(details.description.orEmpty().contains("redesigned Grouple description"))
		assertEquals(setOf("action", "found-family"), details.tags.mapTo(mutableSetOf()) { it.key })
		assertEquals(setOf("Fixture Author"), details.authors)
		assertEquals(MangaState.ONGOING, details.state)
		assertEquals("https://cdn.fixture.test/covers/grouple.jpg", details.coverUrl)
		assertEquals(1, details.chapters?.size)
		assertEquals(1f, details.chapters?.single()?.number)
		assertEquals(1, details.chapters?.single()?.volume)
		assertEquals("/grouple-fixture/vol1/1", details.chapters?.single()?.url)
	}

	@Test
	fun `manga18 replacement domain layouts parse catalogue and details offline`() = runTest {
		val context = FixtureLoaderContext { request ->
			when (request.url.encodedPath) {
				"/" -> fixture("manga18-list.html")
				"/comic/manga18-fixture" -> fixture("manga18-details.html")
				else -> error("Unexpected Manga18 fixture request: ${request.method} ${request.url}")
			}
		}
		val parser = context.newParserInstance(MangaParserSource.HENTAI3ZCC)

		val list = parser.getList(0, SortOrder.UPDATED, MangaListFilter.EMPTY)
		assertEquals(1, list.size)
		assertEquals("Manga18 Fixture", list.single().title)
		assertEquals("/comic/manga18-fixture", list.single().url)

		val details = parser.getDetails(list.single())
		assertTrue(details.description.orEmpty().contains("Manga18 fixture description"))
		assertEquals(setOf("Fixture Author"), details.authors)
		assertEquals(1, details.chapters?.size)
		assertEquals("/comic/manga18-fixture/english", details.chapters?.single()?.url)
	}

	@Test
	fun `gallery redesign parses catalogue details and reader-page count offline`() = runTest {
		val context = FixtureLoaderContext { request ->
			when (request.url.encodedPath) {
				"/" -> fixture("gallery-list.html")
				"/gallery/gallery-fixture/" -> fixture("gallery-details.html")
				"/g/gallery-fixture/1/" -> fixture("gallery-reader.html")
				else -> error("Unexpected gallery fixture request: ${request.method} ${request.url}")
			}
		}
		val parser = context.newParserInstance(MangaParserSource.HENTAIENVY)

		val manga = parser.getList(0, SortOrder.UPDATED, MangaListFilter.EMPTY).single()
		assertEquals("Gallery Fixture", manga.title)
		val details = parser.getDetails(manga)
		assertTrue(details.description.orEmpty().contains("Gallery fixture description"))
		assertEquals(setOf("fixture-tag"), details.tags.mapTo(mutableSetOf()) { it.key })
		val pages = parser.getPages(details.chapters.orEmpty().single())
		assertEquals(2, pages.size)
		assertEquals("/g/gallery-fixture/1/", pages.first().url)
		assertEquals("/g/gallery-fixture/2/", pages.last().url)
	}

	private fun fixture(name: String): String = requireNotNull(
		javaClass.getResource("/fixtures/shared-parser-families/$name"),
	) { "Missing shared parser fixture: $name" }.readText()

	private class FixtureLoaderContext(
		private val responder: (Request) -> String,
	) : MangaLoaderContext() {

		override val cookieJar: CookieJar = CookieJar.NO_COOKIES

		override val httpClient: OkHttpClient = OkHttpClient.Builder()
			.addInterceptor { chain ->
				val request = chain.request()
				Response.Builder()
					.request(request)
					.protocol(Protocol.HTTP_1_1)
					.code(200)
					.message("OK")
					.body(responder(request).toResponseBody("text/html; charset=utf-8".toMediaType()))
					.build()
			}
			.build()

		@Deprecated("Provide a base url")
		override suspend fun evaluateJs(script: String): String? = null

		override suspend fun evaluateJs(baseUrl: String, script: String): String? = null

		override fun getConfig(source: MangaSource): MangaSourceConfig = object : MangaSourceConfig {
			override fun <T> get(key: ConfigKey<T>): T = key.defaultValue
		}

		override fun getDefaultUserAgent(): String = "Kotatsu offline parser fixture"

		override fun redrawImageResponse(response: Response, redraw: (Bitmap) -> Bitmap): Response = response

		override fun createBitmap(width: Int, height: Int): Bitmap = object : Bitmap {
			override val width: Int = width
			override val height: Int = height

			override fun drawBitmap(sourceBitmap: Bitmap, src: Rect, dst: Rect) = Unit
		}
	}
}
