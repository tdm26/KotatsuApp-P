package org.koitharu.kotatsu.sourcehealth.domain

import org.koitharu.kotatsu.core.model.LocalMangaSource
import org.koitharu.kotatsu.core.parser.external.ExternalMangaSource
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SourceEligibilityPolicyTest {

	private val policy = SourceEligibilityPolicy()

	@Test
	fun `verification login rate and temporary states stay visible`() {
		val visibleStates = listOf(
			SourceHealthStatus.NEEDS_VERIFICATION,
			SourceHealthStatus.NEEDS_LOGIN,
			SourceHealthStatus.RATE_LIMITED,
			SourceHealthStatus.TEMPORARY_FAILURE,
			SourceHealthStatus.REGION_OR_NETWORK_RESTRICTED,
			SourceHealthStatus.RECHECK_PENDING,
		)

		visibleStates.forEach { status ->
			assertTrue(status.name, policy.isEligibleForNormalDiscovery(record(status), false))
		}
	}

	@Test
	fun `confirmed unavailable parser broken and fixing are excluded by default`() {
		assertFalse(policy.isEligibleForNormalDiscovery(record(SourceHealthStatus.CONFIRMED_UNAVAILABLE), false))
		assertFalse(policy.isEligibleForNormalDiscovery(record(SourceHealthStatus.PARSER_BROKEN), false))
		assertFalse(policy.isEligibleForNormalDiscovery(record(SourceHealthStatus.FIXING), false))
	}

	@Test
	fun `not checked and expired checks remain eligible without static broken evidence`() {
		assertTrue(policy.isEligibleForNormalDiscovery(record(SourceHealthStatus.UNKNOWN), false))
		assertTrue(policy.isEligibleForNormalDiscovery(record(SourceHealthStatus.STALE), false))
		assertTrue(policy.isEligibleForNormalDiscovery(null, false))
	}

	@Test
	fun `successful dynamic check restores statically broken source`() {
		assertTrue(policy.isEligibleForNormalDiscovery(record(SourceHealthStatus.WORKING), true))
	}

	@Test
	fun `inconclusive dynamic failure does not restore statically broken source`() {
		assertFalse(policy.isEligibleForNormalDiscovery(record(SourceHealthStatus.TEMPORARY_FAILURE), true))
		assertFalse(policy.isEligibleForNormalDiscovery(record(SourceHealthStatus.NEEDS_VERIFICATION), true))
	}

	@Test
	fun `explicit working override restores source`() {
		val record = SourceHealthRecord(
			sourceId = "TEST_SOURCE",
			status = SourceHealthStatus.CONFIRMED_UNAVAILABLE,
			userOverride = SourceHealthStatus.WORKING,
		)

		assertTrue(policy.isEligibleForNormalDiscovery(record, true))
	}

	@Test
	fun `unverified static broken source stays excluded`() {
		assertFalse(policy.isEligibleForNormalDiscovery(null, true))
		assertFalse(policy.isEligibleForNormalDiscovery(record(SourceHealthStatus.UNKNOWN), true))
	}

	@Test
	fun `show unavailable override includes every status`() {
		assertTrue(
			policy.isEligibleForNormalDiscovery(
				record(SourceHealthStatus.CONFIRMED_UNAVAILABLE),
				isStaticallyBroken = true,
				includeUnavailable = true,
			),
		)
	}

	@Test
	fun `health metadata never blocks local or external plugin sources`() {
		val unavailable = record(SourceHealthStatus.CONFIRMED_UNAVAILABLE)
		val plugin = ExternalMangaSource(
			packageName = "org.example.fixture",
			authority = "org.example.fixture.provider",
		)

		assertTrue(policy.isEligibleForNormalDiscovery(LocalMangaSource, unavailable))
		assertTrue(policy.isEligibleForNormalDiscovery(plugin, unavailable))
	}

	private fun record(status: SourceHealthStatus) = SourceHealthRecord(
		sourceId = "TEST_SOURCE",
		status = status,
	)
}
