package org.koitharu.kotatsu.sourcehealth.probe

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.withTimeout
import org.koitharu.kotatsu.BuildConfig
import org.koitharu.kotatsu.core.os.NetworkState
import org.koitharu.kotatsu.core.parser.MangaRepository
import org.koitharu.kotatsu.core.parser.ParserMangaRepository
import org.koitharu.kotatsu.parsers.model.MangaParserSource
import org.koitharu.kotatsu.sourcehealth.data.SourceHealthRepository
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthErrorCategory
import org.koitharu.kotatsu.sourcehealth.domain.SourceHealthRecord
import org.koitharu.kotatsu.sourcehealth.domain.SourceOperation
import org.koitharu.kotatsu.sourcehealth.domain.SourceProbeEvidence
import org.koitharu.kotatsu.sourcehealth.domain.SourceProbeOutcome
import javax.inject.Inject
import javax.inject.Singleton

@Singleton
class SourceProbeRunner @Inject constructor(
	private val repositoryFactory: MangaRepository.Factory,
	private val networkState: NetworkState,
	private val healthRepository: SourceHealthRepository,
	private val classifier: SourceProbeClassifier,
) : SourceProber {

	override fun domainKey(sourceId: String): String {
		val source = sourceId.toParserSource()
		return (repositoryFactory.create(source) as? ParserMangaRepository)?.domain ?: sourceId
	}

	override suspend fun probe(sourceId: String, depth: SourceProbeDepth): SourceHealthRecord {
		val source = sourceId.toParserSource()
		val repository = repositoryFactory.create(source)
		val configuredDomain = (repository as? ParserMangaRepository)?.domain
		val now = System.currentTimeMillis()
		if (!networkState.isOnline()) {
			return healthRepository.record(
				baseEvidence(sourceId, SourceOperation.CATALOG, configuredDomain).copy(
					outcome = SourceProbeOutcome.DEVICE_OFFLINE,
					errorCategory = SourceHealthErrorCategory.DEVICE_OFFLINE,
					summary = "Device offline",
				),
				now,
			)
		}

		var operation = SourceOperation.CATALOG
		val evidence = try {
			withTimeout(PROBE_TIMEOUT_MS) {
				val manga = repository.getList(offset = 0, order = null, filter = null)
				if (manga.isEmpty()) {
					return@withTimeout baseEvidence(sourceId, operation, configuredDomain).copy(
						outcome = SourceProbeOutcome.EMPTY_RESULT,
						errorCategory = SourceHealthErrorCategory.PARSER_EMPTY,
						summary = "Catalog returned no items",
					)
				}
				var summary = "Catalog items=${manga.size}"
				if (depth == SourceProbeDepth.CATALOG_AND_DETAILS) {
					operation = SourceOperation.DETAILS
					val details = repository.getDetails(manga.first())
					check(details.title.isNotBlank()) { "Detailed title is blank" }
					check(details.source == source) { "Detailed source mismatch" }
					summary += "; details valid; chapters=${details.chapters?.size ?: 0}"
				}
				baseEvidence(sourceId, operation, configuredDomain).copy(
					outcome = SourceProbeOutcome.MEANINGFUL_SUCCESS,
					observedDomain = configuredDomain,
					summary = summary,
				)
			}
		} catch (e: TimeoutCancellationException) {
			baseEvidence(sourceId, operation, configuredDomain).copy(
				outcome = SourceProbeOutcome.TRANSIENT_NETWORK_FAILURE,
				errorCategory = SourceHealthErrorCategory.TIMEOUT,
				summary = "Probe timeout",
			)
		} catch (e: CancellationException) {
			throw e
		} catch (e: Throwable) {
			classifier.classify(sourceId, operation, e, configuredDomain, BuildConfig.VERSION_NAME)
		}
		return healthRepository.record(evidence, System.currentTimeMillis())
	}

	private fun baseEvidence(
		sourceId: String,
		operation: SourceOperation,
		configuredDomain: String?,
	) = SourceProbeEvidence(
		sourceId = sourceId,
		operation = operation,
		outcome = SourceProbeOutcome.UNKNOWN_FAILURE,
		configuredDomain = configuredDomain,
		parserVersion = BuildConfig.VERSION_NAME,
	)

	private fun String.toParserSource(): MangaParserSource = MangaParserSource.entries.find { it.name == this }
		?: throw IllegalArgumentException("Unknown parser source: $this")

	private companion object {
		const val PROBE_TIMEOUT_MS = 20_000L
	}
}
