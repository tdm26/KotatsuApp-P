# Kotatsu iPhone target

This directory contains the native SwiftUI iPhone target. It is intentionally separate from the Android Kotlin application in `app/`.

The first iOS milestone supports one real source, MangaDex, through `MangaRepository` and `MangaDexRepository`. It provides safe-only browse/search, manga details, English chapters, and a vertical reader. The Android Kotlin/JVM parser library is not linked into this target.

Build from the repository root with:

```sh
xcodebuild -project ios/Kotatsu.xcodeproj -scheme Kotatsu -sdk iphonesimulator build
```

The project and the existing Android application are distributed under the repository's GPLv3 license. See the root `LICENSE` and `README.md` for the project notices and content disclaimer.
