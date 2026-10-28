# Kotatsu Development Guide

## Recovered projects

- Android application: `C:\Users\TDM\Kotatsu-devel`
- Parser library: `C:\Users\TDM\KotatsuParsers`
- Android Studio: `G:\AndroidFolder`
- Android SDK: `C:\Users\TDM\AppData\Local\Android\Sdk`
- Android Studio runtime: Java 21 (`G:\AndroidFolder\jbr`)
- Parser compiler toolchain: Java 8 (`JAVA8_HOME`)

The Android application is a complete Git working directory restored from the official `devel` branch. Its upstream baseline is commit `34f6e5232bf7f0bcdf8f3fbddb986697518e82a4`. Development work belongs on `personal-development`; the local `devel` branch remains an unmodified reference to `origin/devel`.

The parser library is a separate Git working directory at commit `4d1e521aef7e4d9f41c65adda5e274509e93807c`, on its own `personal-development` branch. This is the same parser revision pinned by the Android application.

## Open in Android Studio

1. Start `G:\AndroidFolder\bin\studio64.exe`.
2. Choose **Open** and select `C:\Users\TDM\Kotatsu-devel`.
3. Use Android Studio's bundled JDK (`G:\AndroidFolder\jbr`).
4. Confirm that the SDK path is `C:\Users\TDM\AppData\Local\Android\Sdk`.
5. Let Gradle synchronize with the versions already declared by the project. Do not accept an AGP, Gradle, Kotlin, or KSP upgrade merely because a newer version is available.

The app is now configured locally to include `C:\Users\TDM\KotatsuParsers` as a composite Gradle build. After restarting Android Studio and synchronizing Gradle, the parser project appears alongside the app project and parser edits are compiled directly into the debug APK. Opening the parser checkout in a second Android Studio/IntelliJ window remains useful for running its focused integration tests.

This local integration is opt-in and machine-specific. The ignored `local.properties` contains:

```properties
kotatsu.parsers.localDir=C:/Users/TDM/KotatsuParsers
```

Removing that line returns the app to its pinned JitPack parser dependency. The parser build reads Java 8 from `JAVA8_HOME`; that user environment variable is already configured on this computer. Restart Android Studio after changing it so the Gradle process inherits the value.

## Command-line build

From PowerShell in `C:\Users\TDM\Kotatsu-devel`:

```powershell
$env:JAVA_HOME = 'G:\AndroidFolder\jbr'
$env:JAVA8_HOME = [Environment]::GetEnvironmentVariable('JAVA8_HOME', 'User')
$env:PATH = "$env:JAVA_HOME\bin;$env:PATH"
.\gradlew.bat clean testDebugUnitTest assembleDebug
```

The first build can take several minutes while Gradle and dependencies are downloaded. Use `clean` after changing AGP, Kotlin, KSP, Hilt, or generated-code configuration. Stale KSP/Hilt output can otherwise produce misleading `WorkerAssistedFactory` errors.

The debug APK is written to:

`C:\Users\TDM\Kotatsu-devel\app\build\outputs\apk\debug\app-debug.apk`

The debug package is `org.koitharu.kotatsu.debug`, so it is separate from the production package `org.koitharu.kotatsu`. Install it from Android Studio or with:

```powershell
& 'C:\Users\TDM\AppData\Local\Android\Sdk\platform-tools\adb.exe' install -r 'C:\Users\TDM\Kotatsu-devel\app\build\outputs\apk\debug\app-debug.apk'
```

Do not install until an intended emulator or test device is visible in `adb devices`. The debug package separation protects the production app, but a backup is still recommended before any data-migration testing.

## Important source locations

- Application entry point and manifest: `app/src/main/AndroidManifest.xml`
- Kotlin application code: `app/src/main/kotlin/org/koitharu/kotatsu`
- UI layouts: `app/src/main/res/layout*`
- Strings, themes, colors, and dimensions: `app/src/main/res/values*`
- Icons and drawables: `app/src/main/res/drawable*` and `app/src/main/res/mipmap*`
- Unit tests: `app/src/test/kotlin`
- Instrumented tests: `app/src/androidTest/kotlin`
- Room schemas: `app/schemas`
- Dependency versions: `gradle/libs.versions.toml`
- Parser dependency wiring: `app/build.gradle`
- Parser implementations: `C:\Users\TDM\KotatsuParsers\src\main\kotlin\org\koitharu\kotatsu\parsers\site`
- Parser integration tests: `C:\Users\TDM\KotatsuParsers\src\test\kotlin\org\koitharu\kotatsu\parsers`

The major application feature packages are named directly under `org.koitharu.kotatsu`, including `reader`, `download`, `favourites`, `history`, `bookmarks`, `settings`, `explore`, `search`, `sync`, and `tracker`.

## How manga sources work

The app does not contain the individual website domains and scraping rules. Its normal production build resolves this dependency through JitPack:

```text
com.github.KotatsuApp:kotatsu-parsers:4d1e521aef
```

The pinned revision is declared as `parsers` in `gradle/libs.versions.toml`, and the dependency is created in `app/build.gradle`. When `kotatsu.parsers.localDir` is present, `settings.gradle` substitutes the local parser project for that module without changing the production version pin.

Each website integration lives in the parser repository. A parser generally declares:

- a stable source ID and display title in `@MangaSourceParser`;
- a default domain in `ConfigKey.Domain` or a shared parser constructor;
- list/search/detail/chapter/page parsing rules;
- optional alternate domains and site-specific headers, cookies, or rate limits.

The app's source settings can override a parser's domain at runtime. This is useful for testing a mirror when the website has moved but the site structure is unchanged. A permanent fix must still be made in the parser repository and tested. If the website template or API changed, replacing only the domain is not sufficient.

## Safe website-link repair workflow

1. Record the exact source title shown in Kotatsu, its old URL, the confirmed new URL, and the failure symptom.
2. Search the parser repository for the title, source ID, or old domain.
3. Confirm whether the new site still uses the same HTML template/API. Do not remove `@Broken` based only on the home page loading.
4. Update `ConfigKey.Domain` or the shared-parser constructor only when the parser contract is unchanged. Otherwise update the parser selectors/API handling as well.
5. Temporarily add the source ID to `MangaSources.kt` and run its `MangaParserTest` cases. Revert the temporary test selection afterward.
6. Verify listing, search, details, chapter list, and image-page retrieval. Authentication or Cloudflare behavior must be tested when applicable.
7. Commit the parser fix on `C:\Users\TDM\KotatsuParsers`'s `personal-development` branch.
8. Integrate a tested parser build into the app in a separate, opt-in change. Do not silently replace the pinned production dependency. A local composite-build switch or a maintained JitPack fork should be added when parser integration work begins.
9. Run the Android unit tests and rebuild the debug APK.

## Current ManhuaTop repair

ManhuaTop is implemented in:

`C:\Users\TDM\KotatsuParsers\src\main\kotlin\org\koitharu\kotatsu\parsers\site\madara\en\TopManhua.kt`

The domain is still `manhuatop.org`, but the website no longer uses the old Madara/WordPress page structure. It now serves catalogue, chapter, and reader data through JSON endpoints. The parser was therefore changed from a generic `MadaraParser` subclass to a site-specific `PagedMangaParser` rather than merely replacing a URL.

The old Madara base class also advertised username/password support. Opening ManhuaTop's source settings made the app search the redesigned site for a username element that no longer exists, producing the **Cannot find username** error. The replacement parser does not implement the authentication provider, so those irrelevant login fields and that lookup are removed for ManhuaTop.

Verified parser behavior:

- catalogue listing and card parsing;
- pagination;
- title search;
- genre/tag loading with duplicate labels removed;
- details and chapter loading;
- reader image pages and image requests;
- domain validation and public-link resolution;
- compilation into the Android debug app through the local composite build.

The repeatable workflow for a later source repair is:

1. Edit that source's parser under `C:\Users\TDM\KotatsuParsers\src\main\kotlin`.
2. Temporarily select its source ID in `src\test\kotlin\org\koitharu\kotatsu\parsers\MangaSources.kt`.
3. Run the relevant `MangaParserTest` cases from the parser checkout, then restore the selector to `names = []`.
4. Synchronize/build `C:\Users\TDM\Kotatsu-devel`; the composite build packages the edited parser automatically.
5. Install the debug APK and test the source on a device before treating details, anti-bot handling, downloads, and reading as verified.

## Source Health development

The Source Auto-Fix & Health Manager is being implemented in milestones. Its verified architecture and current limitations are documented in:

- `docs/SOURCE_HEALTH_ARCHITECTURE.md`
- `docs/SOURCE_AUDIT_RESULTS.md`
- `docs/REPAIR_RECIPES.md`
- `docs/UPGRADE_AND_DATA_SAFETY.md`
- `docs/ACCEPTANCE_STATUS.md`

Run the deterministic health tests with:

```powershell
$env:JAVA_HOME = 'G:\AndroidFolder\jbr'
$env:JAVA8_HOME = [Environment]::GetEnvironmentVariable('JAVA8_HOME', 'User')
$env:PATH = "$env:JAVA_HOME\bin;$env:PATH"
.\gradlew.bat testDebugUnitTest --tests 'org.koitharu.kotatsu.sourcehealth.*'
```

Room migration validation is in `MangaDatabaseTest`, which is an Android instrumentation test. Run it on an attached emulator/device before shipping a build that upgrades an existing database.

The in-app dashboard is available at **Settings → Sources → Source health**. Opening it is read-only. **Check my sources** probes at most 100 library-linked, pinned, explicitly enabled, failing, or recently used sources. **Scan all** is a separate, confirmed action; it is never started by a build, app launch, or dashboard open. Use pause/cancel during a long run, and do not treat challenge/login/rate-limit results as parser defects.

The dashboard headings are filter chips with live full-list counts. Tap **All**, **Working**, **Verification**, **Needs parser repair**, **Temporary**, **Hidden**, or **Not checked** to limit the cards to that category. A validated status update re-runs the selected filter immediately; for example, a successful check removes the card from **Needs parser repair** and places it under **Working**.

Use **Save or copy problem sites** after checking sources. **Save Markdown** creates a timestamped `kotatsu-problem-sites-*.md` file that can be attached to a later Codex task; **Copy for Codex** places the same structured request on the clipboard. The report omits working and unverified/expired sources, groups different failure classes instead of treating every problem as parser code, records stable source IDs and typed evidence, and redacts credential-like text. The generated request tells Codex to treat website/error values as untrusted data, inspect the real parser repository, reproduce the failure, add a regression fixture and rebuild the APK.

Dashboard **Not checked** means there is no trustworthy current result; **Check expired** means the old result passed its TTL. Neither means the site is down. A source can initially appear under **Needs parser repair** because the compiled parser catalog marks it broken; the card now says so and asks you to tap **Check**. A website home page opening is not proof that Kotatsu can parse its catalogue and manga details. Normal discovery filters only **Confirmed unavailable**, **Needs parser repair** (`PARSER_BROKEN`) and **Fixing**. Temporary, verification, login, regional/network and unverified states stay available until stronger evidence exists. Favorites, history, bookmarks, downloads and management views are preserved regardless of health status.

**Scan all** requires an unmetered connection, Data Saver and Battery Saver off, and either at least 20 percent battery or a charger. Those constraints are checked again before each probe so losing Wi-Fi or entering power-saving mode stops queued work. The smaller **Check my sources** path remains available on metered/low-power devices but still refuses offline or Data Saver-restricted execution.

If compatible temporary failures remain after probing, the dashboard changes its label to **Safe auto-fix X of Y** and names the source being retried. This is a bounded catalogue/details retry, not an automatic parser-code or domain rewrite. At most 20 sources are retried per scan; the remaining results stay visible for manual review. Cancel remains available, and every terminal path clears the operation indicator.

For a source marked **Verification required** or **Login required**, use **Verify / open** and complete only the site's normal human flow. When you return to Source Health, the app makes one catalogue/details recheck. It does not auto-open the browser again if the challenge remains.

For a future domain move, open the source's **Settings** action from its Source Health card, change only the domain value, return, and press **Check**. A working home page is not enough: keep the override only when catalogue and representative details succeed. If the structure/API changed, restore the old/default domain, export the problem package, and make a tested parser update instead.

At recovery time the parser tree contains 374 sources annotated `@Broken`; 17 explicitly describe a changed template/structure. This is too broad to repair safely as one bulk URL replacement. Work source-by-source, starting with the sites actually needed.

The current full static inventory is `docs/SOURCE_STATIC_AUDIT.csv`. Rebuild it without making network requests from the app checkout with:

```powershell
.\scripts\audit-kotatsu-sources.ps1 `
    -ParserRoot 'C:\Users\TDM\KotatsuParsers' `
    -OutputCsv '.\docs\SOURCE_STATIC_AUDIT.csv'
```

The script refuses an incomplete result, rejects duplicate IDs, and validates IDs/broken flags against the generated parser enum when the parser project has been built. Missing literal-domain values are expected for sources that inherit domains from shared parser families.

## User data and storage

Favorites, history, bookmarks, source records, statistics, and related manga metadata are stored in the Room database named `kotatsu-db` (schema version 29 in this branch). Schema 28 adds source health and schema 29 adds the bounded repair-attempt ledger. App settings and source-specific overrides use Android `SharedPreferences`.

Downloaded/local manga is managed by `LocalStorageManager`. The default managed folder is named `manga` under the app's internal or external app-specific files directory. Users can also configure additional manga directories. The exact device path therefore depends on the device and the selected storage setting.

Do not edit a production application's private database or storage directly. Use Kotatsu's backup/restore features before migration testing. Debug and production package IDs are separate, so their private app data is also separate.

## Git and recovery rules

- Make changes only on `personal-development` or a feature branch created from it.
- Keep `devel` as the official application baseline and `master` as the official parser baseline.
- Before dependency/toolchain upgrades, commit or create a branch so the change can be rolled back cleanly.
- Never commit `local.properties`, signing keys, tokens, APKs, Gradle caches, or Android Studio machine state.
- Keep parser fixes separate from unrelated app/UI work.
- After a parser change, test the selected source and then run the app regression build.
- The pre-repair Android Studio setup files were preserved locally under `recovery-backup/2026-10-28-pre-git-repair` and are excluded from Git.

## Known maintenance areas

- Website domains, HTML templates, APIs, authentication, anti-bot protection, and image delivery will continue to change.
- JitPack and other hosted dependencies may disappear; preserve source and consider reproducible local publication before that becomes urgent.
- Gradle reports deprecations that will need attention before Gradle 10.
- Existing resource-format, manifest, Room, and Kotlin deprecation warnings should be handled incrementally with regression tests, not through a bulk modernization.
- A Samsung SM-X210 ran the final seven-test instrumentation suite successfully, including schema-27→29 source-data migration, generated backup/restore and old-backup compatibility. An explicit `MainActivity` launch/process check also passed. Reader, download, Source Health UI and ManhuaTop behavior still require manual device testing.

The later Auto Fix data-preservation fixture is `MigrateUseCaseTest`. It validates favorite categories, reading position and page bookmarks against the real Room database, including retaining an unmappable bookmark on the original manga.

`MangaSourcesRepositoryTest` similarly validates confirmed-shutdown hiding and meaningful-success recovery against real Room repositories without changing source settings or user library records. Both fixtures passed as part of the complete nine-test suite on the Medium_Tablet API-35 emulator. The exact current debug APK also cold-launched successfully and remained active until deliberately stopped.

The current complete JVM regression is 77 tests with 0 failures, 0 errors and 1 intentional skip across 19 suites. Both debug APKs compile, all 9 instrumentation tests pass on the Medium_Tablet API-35 emulator, and the current debug APK cold-launches successfully. Discovery-filter fixtures cover independent NSFW, locale, local-manga and external-plugin behavior; operation-state fixtures cover scan completion cleanup, visible post-scan auto-fix and its 20-attempt safety cap; dashboard-filter fixtures prove every health status belongs to exactly one category and a working transition cannot remain in **Needs parser repair**. Aggregate-export tests cover selection, Codex instructions and secret redaction. Emulator UI checks verified all seven filter chips, matching-only repair results, clipboard copy, Android document creation and the saved Markdown contents.
