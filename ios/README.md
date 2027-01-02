# Kotatsu for iPhone & Mac

**This folder is the iPhone and Mac app.** It's a native SwiftUI app, written from scratch, and it's completely separate from the Android app in [`../app/`](../app/). It doesn't use any of the Android or Gradle files in the repo root.

- **iPhone:** iOS 17 or newer.
- **Mac:** Apple-silicon Macs, built from the same project with Mac Catalyst.

## Download

You don't need to build it yourself. The latest builds are on the [**iPhone app (latest)** release](https://github.com/tdm26/KotatsuApp-P/releases/tag/ios-latest):

- **`Kotatsu.ipa`**: the iPhone app. It's unsigned, so install it with Sideloadly or AltStore.
- **`Kotatsu-Duo.ipa`**: the same app for iPhone Duo. It's made with Xcode 27.1, so it can fill the opened screen; `Kotatsu.ipa` only gets an iPhone-sized area there. It's added after the other files by running the workflow with `make_duo` on, because GitHub's Xcode 27 machines are often all taken.
- **`Kotatsu-Mac.zip`**: the Mac app. Unzip it and run `xattr -cr Kotatsu.app` in Terminal before opening it the first time.

The [iPhone app workflow](../.github/workflows/ios.yml) runs the tests and rebuilds `Kotatsu.ipa` and `Kotatsu-Mac.zip` on every push that changes this folder.

## What's in this folder

| Path | What it's for |
|---|---|
| `Kotatsu.xcodeproj` | The Xcode project. Open this. |
| `Kotatsu/` | The app's source code, grouped by feature. |
| `Kotatsu/Sources/` | The manga sites the app reads from (MangaDex, WordPress/Madara-style sites, user-added sites and others). |
| `Kotatsu/Resources/sites.json` | The generated list of supported sites. |
| `Kotatsu/Reader/`, `Library/`, `History/`, `Downloads/`, `Updates/` … | Reader, library, reading history, offline downloads, new-chapter updates and the other screens. |
| `KotatsuWidget/` | The home screen widget and the downloads Live Activity. |
| `KotatsuTests/` | Unit tests, with saved sample site responses in `Fixtures/`. |
| `KotatsuUITests/` | A walkthrough of the real app in the simulator, run by the workflow after the unit tests. |
| `Config/` | `Info.plist` and entitlements for the app and the widget. |
| `scripts/generate_sites.py` | Regenerates `sites.json` from a checkout of the kotatsu-parsers library. |

## Build it yourself

Open `Kotatsu.xcodeproj` in Xcode on a Mac and run the `Kotatsu` scheme. From the repository root on the command line:

```sh
# iPhone simulator
xcodebuild -project ios/Kotatsu.xcodeproj -scheme Kotatsu -sdk iphonesimulator build

# Tests
xcodebuild test -project ios/Kotatsu.xcodeproj -scheme Kotatsu -destination 'platform=iOS Simulator,name=iPhone 16'
```

For the Mac build, see the `mac` job in [`ios.yml`](../.github/workflows/ios.yml).

## License

The iPhone/Mac app and the Android app are both distributed under the repository's GPLv3 license. See the root [`LICENSE`](../LICENSE) and [`README.md`](../README.md) for the project notices and content disclaimer.

## Build 41 features

- **Sync between devices** (Settings › Sync and backup): uses a folder the user picks in iCloud Drive, because Apple's CloudKit needs a paid developer account that sideloaded builds don't have. Library, progress, bookmarks and sites sync through backup files; settings sync through `Kotatsu settings - <device>.plist` files (newest change wins). Syncs on open, on close and every 5 minutes while open.
- **Updatable sources**: the app downloads `ios/Kotatsu/Resources/sites.json` from the `personal-development` branch once a day (`SiteListUpdater`). Editing that file on GitHub fixes or adds Madara/MangaReader/… sites for everyone without a new build. Entries with an engine the installed build doesn't know are skipped. Raise `listVersion` (the first entry) with every change: an app ignores a published list that is older than the one it came with. `scripts/mark_sites.py` does this itself.
- **Site health** (Settings › Sites and content › Sources › Check which sites are working): loads each turned-on site's first page and times it.
- **iPad and Mac**: sidebar navigation on iOS 18+, bigger covers.
- **Global search**: groups the same title across sites ("Best matches") and can include turned-off sites.
- **Shortcuts and Siri**: Continue reading, Check for new chapters, Search manga, Open library.
- **Polish**: first-launch tour, alternative app icons, more colours, sepia reader background.
- **Crash reports** (Settings › Updates, help and about): MetricKit crash and hang reports, uncaught exceptions, unexpected exits and an activity log, shareable as a text file.

## Reading and library features added after build 41

- **Reader**: the next chapter's page list and first images load near the end of a chapter; duplicate chapters from other groups are skipped (only when both name a group); tap the title for the chapter list; sleep timer; optional clock and battery.
- **Library**: filters, unread counts, a Continue reading row and Surprise me. Update checks run up to six sites at once, one request at a time per site.
- **Manga page**: chapter filter and search, "My chapter", a notice for gaps in the chapter list, and personal notes. Notes are part of the iPhone section of a backup, so they sync too.
- **Moving sites**: select titles in the library and use "Move to another site" to find each one elsewhere and move them together. Places, read chapters, categories and notes move along.
- **Downloads**: the queue is kept when the app closes and can be paused. An interrupted chapter keeps its finished pages, and downloads wait for a lost connection to come back. "Save ahead while reading" keeps the next unread chapters of library titles downloaded.
- **Closed sites**: when none of a site's library titles load in three or more update checks over at least three days, the library offers to find them on other sites (`SiteOutages`). Checks where no site answered are ignored.
- **App updates**: once a day the app looks at the `ios-latest` release and tells the user when its build number is higher. The lines in `Kotatsu/Resources/whats-new.txt` (newest first) go into the release text, and the app shows the ones that are new to the person before and after they update, so keep that file to what's new. The release also has `altstore.json`, a source for AltStore and SideStore.
- **Upcoming**: `ReleaseForecast` guesses the next chapter's day from the median gap between recent release days.
- **Keyboard** (Mac, or iPad with a keyboard): arrows and space move, N/P change chapter, B bookmarks, M shows the menu, Esc closes the reader.
- **Comics from files**: CBZ, CBR, CB7, ZIP, PDF and EPUB comics open in the app. RAR and 7z ones are read with the system's libarchive and kept as CBZ (`Local/SystemArchive.swift`). A folder of them can be added as one title with a chapter for each file (`Local/LocalSeries.swift`), and deleted again on its title page.
- **Saving downloads as files**: downloaded chapters can be saved as CBZ, PDF or EPUB, one file for each chapter or several chapters in one file (`Downloads/ComicExport.swift`).
- **Komga**: the comics on your own Komga server can be read in the app. Read marks go both ways (`HomeServer/`). Servers with an OPDS catalog, such as Kavita, are read page by page (`CatalogRepository.swift`); their keys are kept out of ids, backups and sync.
- **Translation in place**: `Reader/PageTranslator.swift` translates pages on the device while they're read, and `Reader/BubblePainter.swift` letters the result over the speech bubbles. `Reader/TextColumns.swift` finds text written from top to bottom, which Apple's text recognition doesn't read.
- **Background that matches the page**: `Reader/PageEdge.swift` takes the colour along a page's sides.
- **Webtoon zoom**: `Reader/StripZoom.swift` draws the whole strip larger on a pinch.
- **Private DNS**: `Core/PrivateDNS.swift`, for internet providers that block sites.
- **Looking up words**: the page tools list the text of a page, with a reading, the dictionary and a translation for each word. Saved words go into backups and can be exported for flash cards (`Reader/PageWords.swift`).
- **Explore**: turned-on sites can be pinned to the top, and files, folders and home servers are on a page of their own (`Explore/OwnComicsView.swift`).
- **Hold to scroll**: a finger held near the top or bottom of a webtoon keeps it scrolling (`Reader/AutoScroller.swift`).
- **Pack for a trip**: downloads as many hours of unread chapters as asked, going by the reader's own pace (`Downloads/TripPacker.swift`).
- **Sites that move**: when a site stops answering, the app follows its front page to the new address, if the name is clearly the same (`Sources/SiteMoves.swift`).
