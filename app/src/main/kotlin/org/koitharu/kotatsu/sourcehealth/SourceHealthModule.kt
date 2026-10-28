package org.koitharu.kotatsu.sourcehealth

import dagger.Binds
import dagger.Module
import dagger.hilt.InstallIn
import dagger.hilt.components.SingletonComponent
import org.koitharu.kotatsu.sourcehealth.probe.SourceProbeRunner
import org.koitharu.kotatsu.sourcehealth.probe.SourceProber
import org.koitharu.kotatsu.sourcehealth.probe.AndroidSourceScanEnvironment
import org.koitharu.kotatsu.sourcehealth.probe.SourceScanEnvironment
import org.koitharu.kotatsu.sourcehealth.data.SourceRepairRepository
import org.koitharu.kotatsu.sourcehealth.repair.SourceRepairLedger

@Module
@InstallIn(SingletonComponent::class)
interface SourceHealthModule {

	@Binds
	fun bindSourceProber(implementation: SourceProbeRunner): SourceProber

	@Binds
	fun bindSourceRepairLedger(implementation: SourceRepairRepository): SourceRepairLedger

	@Binds
	fun bindSourceScanEnvironment(implementation: AndroidSourceScanEnvironment): SourceScanEnvironment
}
