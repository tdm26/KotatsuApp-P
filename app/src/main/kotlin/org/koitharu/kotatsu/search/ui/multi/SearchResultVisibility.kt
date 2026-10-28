package org.koitharu.kotatsu.search.ui.multi

import org.jsoup.HttpStatusException
import org.koitharu.kotatsu.core.exceptions.CaughtException
import org.koitharu.kotatsu.core.exceptions.CloudFlareProtectedException
import org.koitharu.kotatsu.core.exceptions.InteractiveActionRequiredException
import org.koitharu.kotatsu.core.exceptions.WrapperIOException
import org.koitharu.kotatsu.core.model.LocalMangaSource
import org.koitharu.kotatsu.core.model.UnknownMangaSource
import org.koitharu.kotatsu.core.util.ext.isNetworkError
import org.koitharu.kotatsu.parsers.exception.AuthRequiredException
import org.koitharu.kotatsu.parsers.exception.TooManyRequestExceptions
import java.net.HttpURLConnection
import java.net.ProtocolException
import javax.net.ssl.SSLException

internal enum class SearchResultCategory {
	CONTENT,
	VERIFICATION_REQUIRED,
	TEMPORARY_ERROR,
	OTHER_ERROR,
}

internal data class SearchResultVisibility(
	val showVerificationRequired: Boolean,
	val showTemporaryErrors: Boolean,
	val showOtherErrors: Boolean,
) {

	fun isVisible(category: SearchResultCategory): Boolean = when (category) {
		SearchResultCategory.CONTENT -> true
		SearchResultCategory.VERIFICATION_REQUIRED -> showVerificationRequired
		SearchResultCategory.TEMPORARY_ERROR -> showTemporaryErrors
		SearchResultCategory.OTHER_ERROR -> showOtherErrors
	}

	fun isVisible(item: SearchResultsListModel): Boolean =
		item.source === UnknownMangaSource || item.source === LocalMangaSource || isVisible(item.category)
}

internal fun classifySearchResult(error: Throwable?): SearchResultCategory {
	val cause = error?.unwrapSearchError() ?: return SearchResultCategory.CONTENT
	return when {
		cause is CloudFlareProtectedException ||
			cause is InteractiveActionRequiredException ||
			cause is AuthRequiredException -> SearchResultCategory.VERIFICATION_REQUIRED

		cause.isTemporarySearchError() -> SearchResultCategory.TEMPORARY_ERROR
		else -> SearchResultCategory.OTHER_ERROR
	}
}

private fun Throwable.isTemporarySearchError(): Boolean = when (this) {
	is TooManyRequestExceptions,
	is SSLException,
	is ProtocolException -> true

	is HttpStatusException -> statusCode == HttpURLConnection.HTTP_CLIENT_TIMEOUT ||
		statusCode == 429 || statusCode in 500..599

	else -> isNetworkError()
}

private tailrec fun Throwable.unwrapSearchError(): Throwable = when (this) {
	is CaughtException -> cause.unwrapSearchError()
	is WrapperIOException -> cause.unwrapSearchError()
	else -> this
}
