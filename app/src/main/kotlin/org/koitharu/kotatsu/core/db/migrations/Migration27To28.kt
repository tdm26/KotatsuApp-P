package org.koitharu.kotatsu.core.db.migrations

import androidx.room.migration.Migration
import androidx.sqlite.db.SupportSQLiteDatabase

class Migration27To28 : Migration(27, 28) {

	override fun migrate(db: SupportSQLiteDatabase) {
		db.execSQL(
			"""
			CREATE TABLE IF NOT EXISTS source_health (
				source TEXT NOT NULL,
				configured_domain TEXT,
				last_good_domain TEXT,
				status TEXT NOT NULL,
				error_category TEXT,
				operation TEXT,
				verification_required INTEGER NOT NULL,
				last_success_at INTEGER,
				first_failure_at INTEGER,
				last_failure_at INTEGER,
				consecutive_failures INTEGER NOT NULL,
				retry_after_at INTEGER,
				last_remedy TEXT,
				root_cause TEXT,
				confidence TEXT NOT NULL,
				evidence_summary TEXT,
				user_override TEXT,
				user_override_at INTEGER,
				parser_version TEXT,
				checked_at INTEGER NOT NULL,
				expires_at INTEGER NOT NULL,
				PRIMARY KEY(source)
			)
			""".trimIndent(),
		)
		db.execSQL("CREATE INDEX IF NOT EXISTS index_source_health_status ON source_health(status)")
		db.execSQL("CREATE INDEX IF NOT EXISTS index_source_health_expires_at ON source_health(expires_at)")
	}
}
