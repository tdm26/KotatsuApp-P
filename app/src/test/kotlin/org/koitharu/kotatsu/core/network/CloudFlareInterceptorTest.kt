package org.koitharu.kotatsu.core.network

import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CloudFlareInterceptorTest {

	@Test
	fun `http 200 cloudflare challenge is detected as verification`() {
		val response = response(
			"""
			<html><head><title>Just a moment</title></head>
			<body><form id="challenge-form"><script>window._cf_chl_opt = {};</script></form></body></html>
			""".trimIndent(),
		)

		assertTrue(response.isSoftCloudFlareChallenge())
	}

	@Test
	fun `ordinary http 200 parser page is not a verification challenge`() {
		val response = response(
			"<html><body><article class=\"manga-card\">Fixture title</article></body></html>",
		)

		assertFalse(response.isSoftCloudFlareChallenge())
	}

	@Test
	fun `generic http 200 error page is left for parser classification`() {
		val response = response("<html><body><h1>Something went wrong</h1></body></html>")

		assertFalse(response.isSoftCloudFlareChallenge())
	}

	private fun response(body: String): Response = Response.Builder()
		.request(Request.Builder().url("https://fixture.invalid/catalog").build())
		.protocol(Protocol.HTTP_1_1)
		.code(200)
		.message("OK")
		.body(body.toResponseBody("text/html; charset=utf-8".toMediaType()))
		.build()
}
