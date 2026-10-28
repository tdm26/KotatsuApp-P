package org.koitharu.kotatsu.sourcehealth.data

import javax.inject.Inject

class SourceDiagnosticSanitizer @Inject constructor() {

	fun sanitize(value: String?): String? {
		if (value.isNullOrBlank()) {
			return null
		}
		val withoutHeaders = SENSITIVE_HEADER.replace(value.take(MAX_LENGTH)) { match ->
			"${match.groupValues[1]}=[REDACTED]"
		}
		return SENSITIVE_VALUE.replace(withoutHeaders) { match ->
			"${match.groupValues[1]}=[REDACTED]"
		}
	}

	private companion object {
		const val MAX_LENGTH = 512
		val SENSITIVE_HEADER = Regex(
			pattern = "(?i)(authorization|cookie|set-cookie)\\s*[=:]\\s*[^,;\\r\\n]+",
		)
		val SENSITIVE_VALUE = Regex(
			pattern = "(?i)(password|passwd|token|api[_-]?key|session)\\s*[=:]\\s*[^\\s,;&]+",
		)
	}
}
