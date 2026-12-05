# Kotatsu iPhone target

This directory contains the native SwiftUI iPhone target. It is intentionally separate from the Android Kotlin application in `app/`.

The first iOS milestone supports one real source, MangaDex, through `MangaRepository` and `MangaDexRepository`. It provides safe-only browse/search, manga details, English chapters, and a vertical reader. The Android Kotlin/JVM parser library is not linked into this target.

Build from the repository root with:

```sh
xcodebuild -project ios/Kotatsu.xcodeproj -scheme Kotatsu -sdk iphonesimulator build
```

The project and the existing Android application are distributed under the repository's GPLv3 license. See the root `LICENSE` and `README.md` for the project notices and content disclaimer.

## Build 41 features

- **Sync between devices** (Settings › Sync): uses a folder the user picks in iCloud Drive, because Apple's CloudKit needs a paid developer account that sideloaded builds don't have. Library, progress, bookmarks and sites sync through backup files; settings sync through `Kotatsu settings - <device>.plist` files (newest change wins). Syncs on open, on close and every 5 minutes while open.
- **Updatable sources**: the app downloads `ios/Kotatsu/Resources/sites.json` from the `personal-development` branch once a day (`SiteListUpdater`). Editing that file on GitHub fixes or adds Madara/MangaReader/… sites for everyone without a new build. Entries with an engine the installed build doesn't know are skipped.
- **Site health** (Settings › Sources › Check which sites are working): loads each turned-on site's first page and times it.
- **iPad and Mac**: sidebar navigation on iOS 18+, bigger covers.
- **Global search**: groups the same title across sites ("Best matches") and can include turned-off sites.
- **Shortcuts and Siri**: Continue reading, Check for new chapters, Search manga, Open library.
- **Polish**: first-launch tour, alternative app icons, more colours, sepia reader background.
- **Crash reports** (Settings › Crash reports): MetricKit crash and hang reports, uncaught exceptions, unexpected exits and an activity log, shareable as a text file.
