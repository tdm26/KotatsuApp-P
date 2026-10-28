# Kotatsu Development Guide

## Recovered projects

- Android application: `C:\Users\TDM\Kotatsu-devel`
- Parser library: `C:\Users\TDM\KotatsuParsers`
- Android Studio: `G:\AndroidFolder`
- Android SDK: `C:\Users\TDM\AppData\Local\Android\Sdk`
- Android Studio runtime: Java 21 (`G:\AndroidFolder\jbr`)

The Android application is a complete Git working directory restored from the official `devel` branch. Its upstream baseline is commit `34f6e5232bf7f0bcdf8f3fbddb986697518e82a4`. Development work belongs on `personal-development`; the local `devel` branch remains an unmodified reference to `origin/devel`.

The parser library is a separate Git working directory at commit `4d1e521aef7e4d9f41c65adda5e274509e93807c`, on its own `personal-development` branch. This is the same parser revision pinned by the Android application.

## Open in Android Studio

1. Start `G:\AndroidFolder\bin\studio64.exe`.
2. Choose **Open** and select `C:\Users\TDM\Kotatsu-devel`.
3. Use Android Studio's bundled JDK (`G:\AndroidFolder\jbr`).
4. Confirm that the SDK path is `C:\Users\TDM\AppData\Local\Android\Sdk`.
5. Let Gradle synchronize with the versions already declared by the project. Do not accept an AGP, Gradle, Kotlin, or KSP upgrade merely because a newer version is available.

To edit and test manga website integrations directly, open `C:\Users\TDM\KotatsuParsers` as a second Android Studio/IntelliJ project.

## Command-line build

From PowerShell in `C:\Users\TDM\Kotatsu-devel`:

```powershell
$env:JAVA_HOME = 'G:\AndroidFolder\jbr'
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

The app does not contain the individual website domains and scraping rules. It resolves this dependency through JitPack:

```text
com.github.KotatsuApp:kotatsu-parsers:4d1e521aef
```

The pinned revision is declared as `parsers` in `gradle/libs.versions.toml`, and the dependency is created in `app/build.gradle`.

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

At recovery time the parser tree contains 374 files annotated `@Broken`; 16 explicitly say the site is still alive but changed template. This is too broad to repair safely as one bulk URL replacement. Work source-by-source, starting with the sites actually needed.

## User data and storage

Favorites, history, bookmarks, source records, statistics, and related manga metadata are stored in the Room database named `kotatsu-db` (schema version 27). App settings and source-specific overrides use Android `SharedPreferences`.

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
- No emulator or device was attached during recovery, so launch, reader, download, and on-device database behavior still require device testing.
