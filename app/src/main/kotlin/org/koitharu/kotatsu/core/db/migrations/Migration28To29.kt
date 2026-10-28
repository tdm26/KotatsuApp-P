package org.koitharu.kotatsu.core.db.migrations

import androidx.room.migration.Migration
import androidx.sqlite.db.SupportSQLiteDatabase

class Migration28To29 : Migration(28, 29) {

	override fun migrate(db: SupportSQLiteDatabase) {
		db.execSQL(
			"""
			CREATE TABLE IF NOT EXISTS source_repair_history (
				id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
				source TEXT NOT NULL,
				recipe_id TEXT NOT NULL,
				recipe_version INTEGER NOT NULL,
				outcome TEXT NOT NULL,
				started_at INTEGER NOT NULL,
				completed_at INTEGER,
				previous_status TEXT NOT NULL,
				resulting_status TEXT,
				failure_category TEXT,
				summary TEXT,
				rollback_summary TEXT,
				regression_test_id TEXT NOT NULL
			)
			""".trimIndent(),
		)
		db.execSQL(
			"CREATE INDEX IF NOT EXISTS index_source_repair_history_source_started_at " +
				"ON source_repair_history(source, started_at)",
		)
		db.execSQL(
			"CREATE INDEX IF NOT EXISTS index_source_repair_history_source_recipe_id_recipe_version " +
				"ON source_repair_history(source, recipe_id, recipe_version)",
		)
	}
}
