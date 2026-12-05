# Kotatsu for Android

**This folder is the Android app.** It's the original [Kotatsu](https://github.com/KotatsuApp/Kotatsu) manga reader, written in Kotlin. It's completely separate from the iPhone and Mac app in [`../ios/`](../ios/).

- Package: `org.koitharu.kotatsu` (debug builds add `.debug`)
- Runs on Android 6.0 (API 23) and newer
- Manga sites come from the separate [kotatsu-parsers](https://github.com/KotatsuApp/kotatsu-parsers) library

## What's in this folder

| Path | What it's for |
|---|---|
| `build.gradle` | Build settings for the app module (version, build types, dependencies). |
| `src/main/` | The app's source code and resources. |
| `src/debug/`, `src/nightly/`, `src/release/` | Extra code and resources for each build type. |
| `src/test/`, `src/androidTest/` | Unit tests and on-device tests. |
| `proguard-rules.pro` | Code shrinking rules for release builds. |
| `libs/` | Local library files (currently empty). |

The Gradle files that drive this build (`settings.gradle`, `gradle.properties`, `gradle/`, `gradlew`) are in the **repo root**, not in this folder.

## Build it

No Android APK is published in this repo's Releases, so build it yourself. Open the **repo root** in Android Studio and run the `app` configuration, or from the repo root:

```sh
./gradlew assembleDebug
```

The APK ends up in `app/build/outputs/apk/debug/`. For the full setup (JDK, SDK, and working on the parser library alongside the app), see [`DEVELOPMENT_GUIDE.md`](../DEVELOPMENT_GUIDE.md).
