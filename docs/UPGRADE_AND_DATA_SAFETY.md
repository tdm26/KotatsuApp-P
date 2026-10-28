# Upgrade and Data Safety

## Current build identity

The development APK uses package ID `org.koitharu.kotatsu.debug`. It installs beside the production package `org.koitharu.kotatsu`, so installing it does not overwrite or erase the older app. Android also keeps the two apps' private databases separate, which means the debug app cannot automatically see production-app data.

An in-place Android update preserves private app data only when the new APK uses the same package ID and signing certificate as the installed APK. A locally signed build cannot replace an official Kotatsu APK signed by the upstream release key. Do not uninstall the working old app to force installation.

## Safe transfer procedure

1. In the old app, open **Settings → Backup and restore → Create data backup**.
2. Save the generated ZIP somewhere outside the app's private or app-specific storage, such as Downloads, a cloud drive, or a computer.
3. Make a second copy and verify that both files are non-empty before changing either app.
4. Keep the old app installed. Install the development APK beside it.
5. In the development app, open **Settings → Backup and restore → Restore from backup** and select the saved ZIP.
6. Select all required sections and wait for the successful-restore result.
7. Restart the development app and verify favorites, categories, history/reading position, bookmarks, enabled sources, settings, scrobbling, statistics and saved filters.
8. Keep the old app and both backup copies until the new app has been used successfully for several sessions.

The Kotatsu ZIP includes these sections: history, favorite categories, favorites, settings, reader-grid settings, bookmarks, enabled sources, scrobbling, statistics and saved filters. Unknown newer sections are ignored by older readers, and the current reader ignores unknown fields when restoring compatible records.

The reader update adds only ordinary settings preferences for automatic-scroll speed and the resume-after-touch delay. It does not alter manga, chapter, history, bookmark or download schemas. Those reader preferences are included when the **settings** backup section is selected.

## Files not contained in the app-data ZIP

Downloaded manga pages and user-managed local manga folders are not backup sections. Copy those directories separately before uninstalling any build. App-specific files may be deleted by Android when their owning app is uninstalled.

## Database migration

This branch upgrades the Room database additively from schema 27 to 28 (`source_health`) and then 29 (`source_repair_history`). Neither migration drops or rewrites existing manga, favorites, history, bookmarks, source settings or downloads.

`MangaDatabaseTest.migrate27ToCurrentPreservesExistingSourceData` creates a schema-27 database with a representative configured source, migrates it through both new schemas, validates schema 29, verifies every original source field, and checks that both additive tables exist. The first broader backup/restore run exposed a legacy mapping defect where an empty alternate-title or author collection could return as one blank entry. The mapping now stores empty collections as `null`, ignores legacy blank values, and has JVM regression coverage. The final seven-test instrumentation suite passed on a Samsung SM-X210, including schema migration, generated backup/restore and old-backup compatibility.

The existing broken-manga **Auto Fix** path now moves safely mappable page bookmarks together with favorite categories and reading history. It matches chapters by branch plus volume/number, then bounded index fallback. A bookmark whose old chapter cannot be mapped remains attached to the original manga, preserving the user's record instead of guessing or deleting it. Reading page, scroll and stored percentage are retained until the normal post-migration progress recalculation succeeds. A dedicated Hilt/Room instrumentation fixture covers both the mapped and deliberately unmappable cases and passed on the Medium_Tablet API-35 emulator.

Source-health hiding is also non-destructive. A dedicated repository fixture confirms that a shutdown classification changes discovery eligibility only: enabled/pinned/order/last-used/Cloudflare source settings and the manga, favorite category, history and bookmark rows remain unchanged; a meaningful success makes the source eligible again. This fixture passed in the same emulator suite.

## Rollback

The debug and production apps are independent. If the development app has a problem, stop using it and return to the still-installed old app. Do not restore a newer backup over the only older backup copy. Keep dated backups so rollback never depends on a single file.
