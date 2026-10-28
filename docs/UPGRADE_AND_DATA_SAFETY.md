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

## Files not contained in the app-data ZIP

Downloaded manga pages and user-managed local manga folders are not backup sections. Copy those directories separately before uninstalling any build. App-specific files may be deleted by Android when their owning app is uninstalled.

## Database migration

This branch upgrades the Room database additively from schema 27 to 28 (`source_health`) and then 29 (`source_repair_history`). Neither migration drops or rewrites existing manga, favorites, history, bookmarks, source settings or downloads.

`MangaDatabaseTest.migrate27ToCurrentPreservesExistingSourceData` creates a schema-27 database with a representative configured source, migrates it through both new schemas, validates schema 29, verifies every original source field, and checks that both additive tables exist. That migration test and the old-backup restore fixture passed on the connected Samsung SM-X210. The first broader backup/restore run also exposed a legacy mapping defect where an empty alternate-title or author collection could return as one blank entry. The mapping now stores empty collections as `null`, ignores legacy blank values, and has JVM regression coverage. A final complete instrumentation rerun of the corrected backup path is pending because the tablet disconnected.

## Rollback

The debug and production apps are independent. If the development app has a problem, stop using it and return to the still-installed old app. Do not restore a newer backup over the only older backup copy. Keep dated backups so rollback never depends on a single file.
