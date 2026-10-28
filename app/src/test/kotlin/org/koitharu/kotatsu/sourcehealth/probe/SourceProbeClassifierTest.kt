package org.koitharu.kotatsu.sourcehealth.probe

import okhttp3.Headers
import org.jsoup.HttpStatusException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Test
import org.koitharu.kotatsu.core.exceptions.CloudFlareProtectedException
import org.koitharu.kotatsu.parsers.exception.AuthRequiredException
import org.koitharu.kotatsu.parsers.exception.ParseException
import org.koitharu.kotatsu.parsers.exception.TooManyRequestExceptions
import org.koitharu.kotatsu.parsers.model.MangaParserSource
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthErrorCategory
import org.koitharu.kotatsu.sourcehealth.domain.SourceOperation
import org.koitharu.kotatsu.sourcehealth.domain.SourceProbeOutcome
import java.net.SocketTimeoutException

class SourceProbeClassifierTest {

	private val classifier = SourceProbeClassifier()

	@Test
	fun `cloudflare challenge needs human verification`() {
		val result = classify(
			CloudFlareProtectedException(
				url = "https://example.org",
				source = MangaParserSource.TOPMANHUA,
				headers = Headers.Builder().build(),
			),
		)

		assertEquals(SourceProbeOutcome.NEEDS_VERIFICATION, result.outcome)
		assertEquals(SourceHealthErrorCategory.CLOUDFLARE, result.errorCategory)
	}

	@Test
	fun `authentication requirement is not classified unavailable`() {
		val result = classify(AuthRequiredException(MangaParserSource.TOPMANHUA))

		assertEquals(SourceProbeOutcome.NEEDS_LOGIN, result.outcome)
		assertEquals(SourceHealthErrorCategory.AUTHENTICATION, result.errorCategory)
	}

	@Test
	fun `rate limit preserves retry time`() {
		val result = classify(TooManyRequestExceptions("https://example.org", 1_000L))

		assertEquals(SourceProbeOutcome.RATE_LIMITED, result.outcome)
		assertNotNull(result.retryAfterAt)
	}

	@Test
	fun `timeout remains transient`() {
		val result = classify(SocketTimeoutException())

		assertEquals(SourceProbeOutcome.TRANSIENT_NETWORK_FAILURE, result.outcome)
		assertEquals(SourceHealthErrorCategory.TIMEOUT, result.errorCategory)
	}

	@Test
	fun `forbidden response requests verification rather than declaring death`() {
		val result = classify(HttpStatusException("Forbidden", 403, "https://example.org"))

		assertEquals(SourceProbeOutcome.NEEDS_VERIFICATION, result.outcome)
	}

	@Test
	fun `server error remains temporary`() {
		val result = classify(HttpStatusException("Unavailable", 503, "https://example.org"))

		assertEquals(SourceProbeOutcome.SERVER_FAILURE, result.outcome)
		assertEquals(SourceHealthErrorCategory.HTTP_SERVER, result.errorCategory)
	}

	@Test
	fun `parse exception identifies parser breakage`() {
		val result = classify(ParseException("Cannot find cards", "https://example.org"))

		assertEquals(SourceProbeOutcome.PARSER_FAILURE, result.outcome)
		assertEquals(SourceHealthErrorCategory.PARSER_CHANGED, result.errorCategory)
	}

	private fun classify(error: Throwable) = classifier.classify(
		sourceId = "TOPMANHUA",
		operation = SourceOperation.CATALOG,
		throwable = error,
		configuredDomain = "example.org",
		parserVersion = "test",
	)
}
