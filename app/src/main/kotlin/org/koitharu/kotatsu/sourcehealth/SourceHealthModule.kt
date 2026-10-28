package org.koitharu.kotatsu.sourcehealth

import dagger.Binds
import dagger.Module
import dagger.hilt.InstallIn
import dagger.hilt.components.SingletonComponent
import org.koitharu.kotatsu.sourcehealth.probe.SourceProbeRunner
import org.koitharu.kotatsu.sourcehealth.probe.SourceProber

@Module
@InstallIn(SingletonComponent::class)
interface SourceHealthModule {

	@Binds
	fun bindSourceProber(implementation: SourceProbeRunner): SourceProber
}
