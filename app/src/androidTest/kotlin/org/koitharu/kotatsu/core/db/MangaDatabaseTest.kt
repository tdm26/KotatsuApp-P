package org.koitharu.kotatsu.core.db

import androidx.room.testing.MigrationTestHelper
import androidx.sqlite.db.SupportSQLiteDatabase
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class MangaDatabaseTest {

	@get:Rule
	val helper: MigrationTestHelper = MigrationTestHelper(
		InstrumentationRegistry.getInstrumentation(),
		MangaDatabase::class.java,
	)

	private val migrations = getDatabaseMigrations(InstrumentationRegistry.getInstrumentation().targetContext)
	private val forwardMigrations = migrations.filter { it.startVersion < it.endVersion }

	@Test
	fun versions() {
		assertEquals(1, forwardMigrations.first().startVersion)
		repeat(forwardMigrations.size) { i ->
			assertEquals(i + 1, forwardMigrations[i].startVersion)
			assertEquals(i + 2, forwardMigrations[i].endVersion)
		}
		assertEquals(DATABASE_VERSION, forwardMigrations.last().endVersion)
	}

	@Test
	fun migrateAll() {
		helper.createDatabase(TEST_DB, EARLIEST_EXPORTED_SCHEMA).close()
		for (migration in forwardMigrations.filter { it.startVersion >= EARLIEST_EXPORTED_SCHEMA }) {
			helper.runMigrationsAndValidate(
				TEST_DB,
				migration.endVersion,
				true,
				migration,
			).close()
		}
	}

	@Test
	fun prePopulate() {
		val resources = InstrumentationRegistry.getInstrumentation().targetContext.resources
		helper.createDatabase(TEST_DB, DATABASE_VERSION).use {
			DatabasePrePopulateCallback(resources).onCreate(it)
		}
	}

	@Test
	fun migrate27ToCurrentPreservesExistingSourceData() {
		helper.createDatabase(UPGRADE_TEST_DB, 27).use { database ->
			database.execSQL(
				"""
				INSERT INTO sources(source, enabled, sort_key, added_in, used_at, pinned, cf_state)
				VALUES('TOPMANHUA', 1, 42, 1000, 123456789, 1, 2)
				""".trimIndent(),
			)
		}
		val upgradeMigrations = migrations.filter { it.startVersion >= 27 }.toTypedArray()
		helper.runMigrationsAndValidate(
			UPGRADE_TEST_DB,
			DATABASE_VERSION,
			true,
			*upgradeMigrations,
		).use { database ->
			database.query(
				"SELECT enabled, sort_key, added_in, used_at, pinned, cf_state FROM sources WHERE source = 'TOPMANHUA'",
			).use { cursor ->
				assertTrue(cursor.moveToFirst())
				assertEquals(1, cursor.getInt(0))
				assertEquals(42, cursor.getInt(1))
				assertEquals(1000, cursor.getInt(2))
				assertEquals(123456789L, cursor.getLong(3))
				assertEquals(1, cursor.getInt(4))
				assertEquals(2, cursor.getInt(5))
			}
			assertTableExists(database, TABLE_SOURCE_HEALTH)
			assertTableExists(database, TABLE_SOURCE_REPAIR_HISTORY)
		}
	}

	private fun assertTableExists(database: SupportSQLiteDatabase, table: String) {
		database.query(
			"SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = ?",
			arrayOf(table),
		).use { cursor ->
			assertTrue(cursor.moveToFirst())
			assertEquals(1, cursor.getInt(0))
		}
	}

	private companion object {

		const val TEST_DB = "test-db"
		const val UPGRADE_TEST_DB = "upgrade-test-db"
		const val EARLIEST_EXPORTED_SCHEMA = 27
	}
}
