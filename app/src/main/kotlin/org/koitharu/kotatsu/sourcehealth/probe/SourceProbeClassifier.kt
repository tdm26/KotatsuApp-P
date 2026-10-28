package org.koitharu.kotatsu.sourcehealth.probe

import org.jsoup.HttpStatusException
import org.koitharu.kotatsu.core.exceptions.CaughtException
import org.koitharu.kotatsu.core.exceptions.CloudFlareBlockedException
import org.koitharu.kotatsu.core.exceptions.CloudFlareProtectedException
import org.koitharu.kotatsu.core.exceptions.InteractiveActionRequiredException
import org.koitharu.kotatsu.core.exceptions.WrapperIOException
import org.koitharu.kotatsu.parsers.exception.AuthRequiredException
import org.koitharu.kotatsu.parsers.exception.ParseException
import org.koitharu.kotatsu.parsers.exception.TooManyRequestExceptions
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthErrorCategory
import org.koitharu.kotatsu.sourcehealth.domain.SourceOperation
import org.koitharu.kotatsu.sourcehealth.domain.SourceProbeEvidence
import org.koitharu.kotatsu.sourcehealth.domain.SourceProbeOutcome
import java.net.ConnectException
import java.net.HttpURLConnection
import java.net.NoRouteToHostException
import java.net.SocketException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import javax.inject.Inject
import javax.net.ssl.SSLException

class SourceProbeClassifier @Inject constructor() {

	fun classify(
		sourceId: String,
		operation: SourceOperation,
		throwable: Throwable,
		configuredDomain: String?,
		parserVersion: String?,
	): SourceProbeEvidence {
		val error = throwable.unwrap()
		val base = SourceProbeEvidence(
			sourceId = sourceId,
			operation = operation,
			outcome = SourceProbeOutcome.UNKNOWN_FAILURE,
			configuredDomain = configuredDomain,
			summary = error::class.java.simpleName,
			parserVersion = parserVersion,
		)
		return when (error) {
			is CloudFlareProtectedException -> base.copy(
				outcome = SourceProbeOutcome.NEEDS_VERIFICATION,
				errorCategory = SourceHealthErrorCategory.CLOUDFLARE,
			)
			is CloudFlareBlockedException -> base.copy(
				outcome = SourceProbeOutcome.REGION_OR_NETWORK_RESTRICTED,
				errorCategory = SourceHealthErrorCategory.REGION_BLOCK,
			)
			is AuthRequiredException -> base.copy(
				outcome = SourceProbeOutcome.NEEDS_LOGIN,
				errorCategory = SourceHealthErrorCategory.AUTHENTICATION,
			)
			is InteractiveActionRequiredException -> base.copy(
				outcome = SourceProbeOutcome.NEEDS_VERIFICATION,
				errorCategory = SourceHealthErrorCategory.CAPTCHA,
			)
			is TooManyRequestExceptions -> base.copy(
				outcome = SourceProbeOutcome.RATE_LIMITED,
				errorCategory = SourceHealthErrorCategory.RATE_LIMIT,
				retryAfterAt = error.retryAt?.toEpochMilli(),
			)
			is UnknownHostException -> base.copy(
				outcome = SourceProbeOutcome.TRANSIENT_NETWORK_FAILURE,
				errorCategory = SourceHealthErrorCategory.DNS,
			)
			is SocketTimeoutException -> base.copy(
				outcome = SourceProbeOutcome.TRANSIENT_NETWORK_FAILURE,
				errorCategory = SourceHealthErrorCategory.TIMEOUT,
			)
			is SSLException -> base.copy(
				outcome = SourceProbeOutcome.TRANSIENT_NETWORK_FAILURE,
				errorCategory = SourceHealthErrorCategory.TLS,
			)
			is ConnectException,
			is NoRouteToHostException,
			is SocketException -> base.copy(
				outcome = SourceProbeOutcome.TRANSIENT_NETWORK_FAILURE,
				errorCategory = SourceHealthErrorCategory.UNKNOWN,
			)
			is HttpStatusException -> classifyHttpStatus(base, error.statusCode)
			is ParseException,
			is IllegalArgumentException,
			is IllegalStateException -> base.copy(
				outcome = SourceProbeOutcome.PARSER_FAILURE,
				errorCategory = SourceHealthErrorCategory.PARSER_CHANGED,
			)
			else -> base
		}
	}

	private fun classifyHttpStatus(base: SourceProbeEvidence, statusCode: Int): SourceProbeEvidence = when (statusCode) {
		HttpURLConnection.HTTP_UNAUTHORIZED -> base.copy(
			outcome = SourceProbeOutcome.NEEDS_LOGIN,
			errorCategory = SourceHealthErrorCategory.AUTHENTICATION,
		)
		HttpURLConnection.HTTP_FORBIDDEN -> base.copy(
			outcome = SourceProbeOutcome.NEEDS_VERIFICATION,
			errorCategory = SourceHealthErrorCategory.CAPTCHA,
		)
		429 -> base.copy(
			outcome = SourceProbeOutcome.RATE_LIMITED,
			errorCategory = SourceHealthErrorCategory.RATE_LIMIT,
		)
		in 500..599 -> base.copy(
			outcome = SourceProbeOutcome.SERVER_FAILURE,
			errorCategory = SourceHealthErrorCategory.HTTP_SERVER,
		)
		else -> base.copy(
			outcome = SourceProbeOutcome.UNKNOWN_FAILURE,
			errorCategory = SourceHealthErrorCategory.HTTP_CLIENT,
		)
	}

	private tailrec fun Throwable.unwrap(): Throwable = when (this) {
		is CaughtException -> cause.unwrap()
		is WrapperIOException -> cause.unwrap()
		else -> this
	}
}
