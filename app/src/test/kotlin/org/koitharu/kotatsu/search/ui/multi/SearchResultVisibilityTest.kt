package org.koitharu.kotatsu.search.ui.multi

import org.jsoup.HttpStatusException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.koitharu.kotatsu.core.model.LocalMangaSource
import org.koitharu.kotatsu.core.exceptions.InteractiveActionRequiredException
import org.koitharu.kotatsu.parsers.model.MangaParserSource
import java.net.UnknownHostException

class SearchResultVisibilityTest {

	@Test
	fun `successful content is always visible`() {
		val visibility = SearchResultVisibility(
			showVerificationRequired = false,
			showTemporaryErrors = false,
			showOtherErrors = false,
		)

		assertEquals(SearchResultCategory.CONTENT, classifySearchResult(null))
		assertTrue(visibility.isVisible(SearchResultCategory.CONTENT))
	}

	@Test
	fun `captcha and interactive actions have their own category`() {
		val error = InteractiveActionRequiredException(
			source = MangaParserSource.entries.first(),
			url = "https://example.org/challenge",
		)

		assertEquals(SearchResultCategory.VERIFICATION_REQUIRED, classifySearchResult(error))
	}

	@Test
	fun `temporary network and server failures are separate from source errors`() {
		assertEquals(SearchResultCategory.TEMPORARY_ERROR, classifySearchResult(UnknownHostException()))
		assertEquals(
			SearchResultCategory.TEMPORARY_ERROR,
			classifySearchResult(HttpStatusException("Unavailable", 503, "https://example.org")),
		)
		assertEquals(
			SearchResultCategory.OTHER_ERROR,
			classifySearchResult(HttpStatusException("Forbidden", 403, "https://example.org")),
		)
	}

	@Test
	fun `each error toggle controls only its category`() {
		val verificationOnly = SearchResultVisibility(
			showVerificationRequired = true,
			showTemporaryErrors = false,
			showOtherErrors = false,
		)

		assertTrue(verificationOnly.isVisible(SearchResultCategory.VERIFICATION_REQUIRED))
		assertFalse(verificationOnly.isVisible(SearchResultCategory.TEMPORARY_ERROR))
		assertFalse(verificationOnly.isVisible(SearchResultCategory.OTHER_ERROR))
	}

	@Test
	fun `remote errors are filtered while local errors remain visible`() {
		val hideRemoteErrors = SearchResultVisibility(false, false, false)
		val remoteError = SearchResultsListModel(
			titleResId = 0,
			source = MangaParserSource.entries.first(),
			listFilter = null,
			sortOrder = null,
			list = emptyList(),
			error = UnknownHostException(),
		)
		val localError = remoteError.copy(source = LocalMangaSource)

		assertFalse(hideRemoteErrors.isVisible(remoteError))
		assertTrue(hideRemoteErrors.isVisible(localError))
	}
}
