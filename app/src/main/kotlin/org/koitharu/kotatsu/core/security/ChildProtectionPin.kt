package org.koitharu.kotatsu.core.security

import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.PBEKeySpec
import okio.ByteString.Companion.decodeBase64
import okio.ByteString.Companion.toByteString

object ChildProtectionPin {

	private const val VERSION = "v1"
	private const val ITERATIONS = 120_000
	private const val SALT_BYTES = 16
	private const val KEY_BITS = 256
	private const val SEPARATOR = '$'

	fun create(pin: CharSequence, random: SecureRandom = SecureRandom()): String {
		require(isValidFormat(pin))
		val salt = ByteArray(SALT_BYTES).also(random::nextBytes)
		val hash = derive(pin, salt, ITERATIONS)
		return listOf(
			VERSION,
			ITERATIONS.toString(),
			encode(salt),
			encode(hash),
		).joinToString(SEPARATOR.toString())
	}

	fun verify(pin: CharSequence, encoded: String?): Boolean {
		if (!isValidFormat(pin) || encoded.isNullOrEmpty()) {
			return false
		}
		return runCatching {
			val parts = encoded.split(SEPARATOR)
			if (parts.size != 4 || parts[0] != VERSION) {
				return false
			}
			val iterations = parts[1].toInt()
			if (iterations !in 10_000..1_000_000) {
				return false
			}
			val salt = decode(parts[2])
			val expected = decode(parts[3])
			MessageDigest.isEqual(expected, derive(pin, salt, iterations))
		}.getOrDefault(false)
	}

	fun isValidFormat(pin: CharSequence): Boolean =
		pin.length in 4..8 && pin.all(Char::isDigit)

	private fun derive(pin: CharSequence, salt: ByteArray, iterations: Int): ByteArray {
		val chars = CharArray(pin.length) { pin[it] }
		return try {
			val spec = PBEKeySpec(chars, salt, iterations, KEY_BITS)
			try {
				SecretKeyFactory.getInstance("PBKDF2WithHmacSHA1").generateSecret(spec).encoded
			} finally {
				spec.clearPassword()
			}
		} finally {
			chars.fill('\u0000')
		}
	}

	private fun encode(value: ByteArray): String =
		value.toByteString().base64()

	private fun decode(value: String): ByteArray =
		checkNotNull(value.decodeBase64()).toByteArray()
}
