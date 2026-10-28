package org.koitharu.kotatsu.core.network

import okhttp3.Interceptor
import okhttp3.Response
import okio.IOException
import org.koitharu.kotatsu.core.exceptions.CloudFlareBlockedException
import org.koitharu.kotatsu.core.exceptions.CloudFlareProtectedException
import org.koitharu.kotatsu.parsers.model.MangaSource
import org.koitharu.kotatsu.parsers.network.CloudFlareHelper

class CloudFlareInterceptor : Interceptor {

	override fun intercept(chain: Interceptor.Chain): Response {
		val request = chain.request()
		val response = chain.proceed(request)
		return when (CloudFlareHelper.checkResponseForProtection(response)) {
			CloudFlareHelper.PROTECTION_BLOCKED -> response.closeThrowing(
				CloudFlareBlockedException(
					url = request.url.toString(),
					source = request.tag(MangaSource::class.java),
				),
			)

			CloudFlareHelper.PROTECTION_CAPTCHA -> response.closeThrowing(
				CloudFlareProtectedException(
					url = request.url.toString(),
					source = request.tag(MangaSource::class.java),
					headers = request.headers,
				),
			)

			else -> if (response.isSoftCloudFlareChallenge()) {
				response.closeThrowing(
					CloudFlareProtectedException(
						url = request.url.toString(),
						source = request.tag(MangaSource::class.java),
						headers = request.headers,
					),
				)
			} else {
				response
			}
		}
	}

	private fun Response.closeThrowing(error: IOException): Nothing {
		try {
			close()
		} catch (e: Exception) {
			error.addSuppressed(e)
		}
		throw error
	}
}

/**
 * Some protection pages deliberately return HTTP 200. Detect only strong Cloudflare challenge
 * markers so ordinary HTML errors remain available to the parser instead of becoming false
 * verification prompts.
 */
internal fun Response.isSoftCloudFlareChallenge(): Boolean {
	if (code != 200 || body?.contentType()?.let { it.type == "text" && it.subtype == "html" } != true) {
		return false
	}
	val html = peekBody(SOFT_CHALLENGE_PEEK_BYTES).string()
	return html.contains("window._cf_chl_opt", ignoreCase = true) ||
		html.contains("id=\"challenge-error-title\"", ignoreCase = true) ||
		html.contains("id='challenge-error-title'", ignoreCase = true) ||
		(
			html.contains("challenge-form", ignoreCase = true) &&
				html.contains("cf-chl", ignoreCase = true)
		)
}

private const val SOFT_CHALLENGE_PEEK_BYTES = 256L * 1024L
