# Project State

Last updated: 2026-10-28

## Current baseline

- Project: Kotatsu Android application
- Local path: `C:\Users\TDM\Kotatsu-devel`
- Upstream: `https://github.com/KotatsuApp/Kotatsu.git`
- Original branch: `devel`
- Original commit: `34f6e5232bf7f0bcdf8f3fbddb986697518e82a4`
- Active branch: `personal-development`
- Android package: `org.koitharu.kotatsu`
- Debug package: `org.koitharu.kotatsu.debug`
- Version: `9.4.1` (`versionCode` 1033)

The original source snapshot was correct, but it was missing `.git` history and had seven Android Studio upgrade edits. Full upstream Git history was restored. The seven edits were backed up and the active source was returned to the official baseline versions: AGP 8.13.0, Gradle 9.0.0, Kotlin 2.2.10, and KSP 2.2.10-2.0.2.

## Parser repository

- Local path: `C:\Users\TDM\KotatsuParsers`
- Upstream: `https://github.com/KotatsuApp/kotatsu-parsers.git`
- Original branch: `master`
- Commit pinned by app: `4d1e521aef7e4d9f41c65adda5e274509e93807c`
- Active branch: `personal-development`

Permanent manga website/domain/parser repairs belong in this repository, not in the Android app repository.

## Verified setup

- Android Studio found at `G:\AndroidFolder` (`AI-253.31033.145.2533.15113396`).
- Android SDK found at `C:\Users\TDM\AppData\Local\Android\Sdk`.
- Android Studio JBR is Java 21.0.10.
- Gradle wrapper 9.0.0 downloaded and ran successfully.
- Clean command executed: `clean testDebugUnitTest assembleDebug`.
- Result: `BUILD SUCCESSFUL`.
- Unit tests: 13 run, 0 failures, 0 errors, 1 skipped.
- Debug APK: `app/build/outputs/apk/debug/app-debug.apk`.
- APK SHA-256: `73F34A70CB45AF17679726C6C17ED07F46804F98E28B5E5639B171093D5FCCAE`.
- APK metadata verified as `org.koitharu.kotatsu.debug`, min SDK 23, target/compile SDK 36.

The first non-clean build failed in KSP/Hilt with invalid generic `WorkerAssistedFactory<T>` diagnostics. A clean rebuild passed. Root cause: stale generated output left by the earlier AGP/KSP upgrade attempt.

## Unverified or pending

- No ADB device or emulator was attached. App launch and on-device feature regression testing have not run.
- No individual manga website was changed yet because the requested broken source names/new domains were not supplied.
- The app still uses the official JitPack parser revision. An opt-in local parser integration mechanism should be added when the first parser repair is selected.
- Existing build warnings include translation placeholder warnings, `android:extractNativeLibs`/legacy packaging guidance, a Room transaction warning, Gradle 10 deprecations, and Kotlin/Android API deprecations. They do not block the current baseline build.

## Next safe phase

1. Select one broken manga source by its exact in-app name.
2. Confirm its current official domain and whether its template/API changed.
3. Repair and narrowly test its parser in `C:\Users\TDM\KotatsuParsers`.
4. Add opt-in local parser substitution to the Android build, or publish the maintained parser fork.
5. Rebuild the debug APK and test that source on an emulator/device.
