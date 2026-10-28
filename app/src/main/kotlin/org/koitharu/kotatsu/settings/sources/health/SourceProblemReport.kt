package org.koitharu.kotatsu.settings.sources.health

data class SourceProblemReport(
	val fileName: String,
	val content: String,
	val problemCount: Int,
	val parserCodeCandidateCount: Int,
)
