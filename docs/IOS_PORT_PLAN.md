# iPhone App Port Plan

## Current state

Kotatsu is currently a native Android application. Its UI, persistence, background work, file access, notifications, widgets, authentication and reader are built around Android APIs. There is no iOS target, shared Kotlin Multiplatform module, Swift package, or Xcode project in this checkout.

The separate `KotatsuParsers` repository is a Kotlin/JVM library. Its current build uses `java-library`, OkHttp, Okio, Jsoup, `org.json`, AndroidX collection and a Kotlin Symbol Processing generator. It cannot be linked into an iPhone app as-is. The Android app also depends on the library's generated parser registry and Android-oriented configuration/network integration.

The current workspace is on Windows. The user has a Mac running in VMware, which can provide Xcode for simulator/device builds and signing. The Mac VM is not directly exposed to this workspace, so iOS compilation and runtime validation must happen after the project is shared/opened in that VM unless a build bridge is configured.

## Recommended architecture

Use a native SwiftUI iPhone app with a Kotlin Multiplatform shared module introduced incrementally. Keep Android's existing Activities, Fragments, Room database, WorkManager jobs and reader intact while extracting stable platform-independent domain rules and data contracts behind interfaces. Implement iOS persistence, networking, file access, background behavior, navigation and UI with iOS APIs. Share only code that can compile and be tested for both targets; do not move Android framework types into shared code.

The parser library is a separate major workstream. Before sharing it with iOS, inventory JVM-specific APIs and generated code, then choose between (a) porting parser transport/HTML/JSON abstractions to multiplatform-compatible dependencies and compiling the parser registry for iOS, or (b) implementing a separately maintained Swift parser layer. Keep parser behavior behind a platform-neutral contract so the app's library and reader do not depend on either implementation. Do not promise all 1,200+ sources on iOS until representative parsers and the registry have been proven on-device.

## Phased delivery

1. **Platform contract and product scope** — document iOS capabilities, data ownership, backup/sync compatibility, source and parser interface, minimum iOS version, and distribution target. The initial target is a staged reading MVP; confirm any release requirements that change that scope before implementing platform-specific behavior.
2. **Shared core seam** — add common domain contracts and deterministic tests; preserve Android behavior through adapters. Avoid broad package moves until the boundaries are exercised.
3. **iOS app foundation** — create the Xcode/SwiftUI target on a Mac, set app identity and signing, add navigation, theme, persistence, networking and secure settings foundations.
4. **Vertical feature slice** — implement source/catalog discovery through search, manga details, chapter selection, image reading, history and favorites. Validate this flow on iPhone and retain Android regression coverage.
5. **Offline and account features** — add downloads/import, backup interoperability, sync, tracking services, and platform-appropriate background/notification behavior. Reconcile backup schema and credentials before sharing user data.
6. **Remaining product parity and release** — migrate advanced filters, categories, bookmarks, reader gestures/settings, source health, content protection, accessibility/localization and tablet layouts; then complete device, privacy and distribution review.

## Existing behavior to preserve

- Android remains a supported app and its current project/build remains the reference implementation during the port.
- Stable manga, chapter, page, source and library identifiers should survive import/export between platforms.
- Existing backup compatibility and data-protection rules must be preserved; iOS storage migration must not mutate Android data.
- Source verification, rate limiting, cookies, user domain settings, child protection, and adult-content redaction need equivalent explicit behavior on iOS.
- The reader should preserve the user's original page order, reading direction, gestures and progress semantics.

## Validation gates

- Run existing Android unit and instrumentation suites after every shared-core extraction.
- Build shared code for Android and iOS targets in CI or on a Mac; test platform-neutral rules without network access.
- Use deterministic parser fixtures for catalogue, search, details, chapters and page URLs, plus live-site checks as a separate opt-in activity.
- Validate import/export round trips and protected settings across both platforms before advertising data interoperability.
- Exercise the iPhone reader and offline library on real iOS devices; simulator-only checks do not validate all file, memory and background behavior.

## Immediate next step

Start with a focused feature and data-contract design, then prototype the parser contract against a small representative parser set. Do not scaffold a decorative iOS shell as if it were a conversion. The first shippable slice should be chosen explicitly because parser reuse, feature parity and release target determine the implementation path.

## Milestone 1 delivered on `personal-development`

The first native SwiftUI reading slice is now integrated under `ios/`:

- `ios/Kotatsu.xcodeproj` provides the iPhone app and test target with a minimum deployment target of iOS 17.0.
- `MangaRepository` defines a source-neutral boundary for search, details and page loading.
- `MangaDexRepository` uses MangaDex's public API and At-Home endpoint for real browse/search, manga details, English chapters and page URLs.
- SwiftUI screens provide loading, empty, error and unavailable states across browse, details and the vertical reader.
- Safe-only content policy is applied during search and rechecked during details loading.
- MangaDex manga/chapter IDs and At-Home page order are preserved.
- Fixture-driven tests cover unsafe-result filtering, stable identity, chapter/page order and the view-model search-to-reader flow.

MangaDex is the only supported iPhone source in this milestone. The Android `kotatsu-parsers` Kotlin/JVM library remains Android-only; no claim is made that the Android source catalog works on iPhone.

### Mac verification record

The original iOS commit was built and tested on the Mac with Xcode 26.2. The exact commands and results from that verification were:

```sh
xcodebuild -quiet -project ios/Kotatsu.xcodeproj -scheme Kotatsu \
  -sdk iphonesimulator -configuration Debug \
  -derivedDataPath /private/tmp/kotatsu-ios-build build CODE_SIGNING_ALLOWED=NO
```

Result: passed.

```sh
xcodebuild -quiet -project ios/Kotatsu.xcodeproj -scheme Kotatsu \
  -sdk iphonesimulator -configuration Debug \
  -derivedDataPath /private/tmp/kotatsu-ios-tests \
  build-for-testing CODE_SIGNING_ALLOWED=NO
```

Result: passed.

The four deterministic tests passed on the iPhone 15 simulator (iOS 17.5), and the app installed and launched as `com.kotatsu.reader`. The fixture suite does not scan live sites.

## Milestone 2 delivered: reading history and position

Reading progress is persisted locally in a versioned `UserDefaults` record under `kotatsu.reading-progress.v1`. The stable manga ID keys the latest history entry; each record stores the stable chapter ID, page index, page count, display metadata and update time.

- Added a History tab with the latest chapter/page position per manga and deletion.
- Added Continue reading to manga details when the saved chapter remains available.
- Restored the saved page through `ScrollViewReader` when reopening a chapter.
- Recorded page visibility after the initial restore, clamping indexes to the loaded page count.
- Added deterministic tests for persistence across reloads, stable IDs, latest-entry replacement and reader restore/update behavior.
- Kept progress iOS-local; Android Room data and cross-platform backup formats are unchanged.

### Verification record

The private branch was verified with Xcode 26.2 using:

```sh
xcodebuild -quiet -project ios/Kotatsu.xcodeproj -scheme Kotatsu \
  -sdk iphonesimulator -configuration Debug \
  -derivedDataPath /private/tmp/kotatsu-ios-progress-build build CODE_SIGNING_ALLOWED=NO

xcodebuild -quiet -project ios/Kotatsu.xcodeproj -scheme Kotatsu \
  -sdk iphonesimulator -configuration Debug \
  -derivedDataPath /private/tmp/kotatsu-ios-progress-tests build-for-testing CODE_SIGNING_ALLOWED=NO

xcodebuild -quiet -project ios/Kotatsu.xcodeproj -scheme Kotatsu \
  -destination 'platform=iOS Simulator,id=C4E90A38-2CE9-4C77-AE98-D1BB6DA88583' \
  -derivedDataPath /private/tmp/kotatsu-ios-progress-tests \
  test-without-building CODE_SIGNING_ALLOWED=NO
```

The build and test-bundle build passed. The simulator run passed all 7 tests on iPhone 15, iOS 17.5. The built app was installed and launched as `com.kotatsu.reader` on the same simulator.

### Next iOS milestone

Add image caching and reader settings while keeping the provider interface independent for future native source adapters. Preserve the Android source-health, kids-protection and parser-repair behavior as the reference during that expansion.

## Milestone 3: content visibility settings

The iPhone app now has a persisted Settings tab with three explicit content modes:

- **Kids friendly**: MangaDex titles labeled `safe` only; this remains the default.
- **Adult**: MangaDex `suggestive`, `erotica` and `pornographic` ratings.
- **Show all**: all known MangaDex ratings plus unclassified titles.

Changing the setting refreshes Browse, and the repository applies the same policy to search results and direct manga-details requests. The selected mode is stored locally under `kotatsu.content-filter.v1`; it does not alter Android preferences or backup data. Fixture tests cover all three filtering outcomes and settings persistence.

The Settings source section is intentionally truthful: MangaDex is the only native iPhone provider currently enabled. The Android catalog contains Kotlin/JVM parser implementations and cannot be loaded by SwiftUI. Each additional source needs a native provider implementing the existing `MangaRepository` browse, details, chapter and page contract before it can be enabled.

### Verification record

With Xcode 26.2, the iPhone simulator test bundle build passed after adding this milestone. An initial simulator attempt stalled during destination startup, but rerunning with the iPhone 15 simulator booted and `-parallel-testing-enabled NO` completed the suite successfully; the updated result is recorded below. The connected iPhone device build remains signed through the Apple Development certificate and team profile after removing the app target's `CODE_SIGNING_ALLOWED = NO` setting.

## Milestone 4: MangaDex chapter and page loading

The reader failure was traced to the chapter-feed request. The iOS client was sending `contentRating[]` to `GET /manga/{id}/feed`. MangaDex applies content-rating filtering to the manga list request; the feed request uses feed parameters such as language and ordering. The unsupported filter caused a real manga's chapter feed to return no chapters, so the reader could never reach page loading.

The provider now keeps the content policy on manga search and direct manga validation, removes the unsupported feed filter, and preserves the existing English chapter ordering. Page URLs remain constructed from the real MangaDex@Home response: `baseUrl/data/{chapter.hash}/{chapter.data filename}`. The reader now shows page loading progress, a visible decode/network failure message, and a retry action for individual page images.

The source-neutral `MangaRepository` contract now also exposes a stable `MangaSource` descriptor. Only a provider with the complete search, details, chapters and page flow is listed as supported; the iPhone catalog currently contains MangaDex only.

### Verification record

The live API trace used a real MangaDex manga and chapter without scanning the catalog broadly:

- The manga feed returned a real English chapter with stable ID `d5431b60-a7c2-49b5-ac5c-872d02ab05c8` and 25 ordered pages after removing `contentRating[]`.
- `GET /at-home/server/{chapterId}` returned `baseUrl`, a chapter hash and ordered filenames.
- The first constructed page URL returned HTTP 200 with `image/png` and 1,142,940 bytes.
- The iPhone 15 simulator ran all 9 deterministic tests with 0 failures.
- The arm64 device build succeeded with the Apple Development certificate, installed on the connected iPhone 14,3 running iOS 18.6, and launched as `com.kotatsu.reader`.

The request and URL construction follow the official [MangaDex API documentation](https://gitlab.com/mangadex-pub/mangadex-api-docs/-/blob/main/index.md). The app does not use fixture images in its production reader path.

### Android source parity boundary

The Android app resolves parser-backed sources through `MangaParserSource`, creates a parser with `MangaLoaderContext`, calls parser list/details/page methods, and resolves each `MangaPage` URL through the Kotlin/JVM `kotatsu-parsers` dependency. The current Mac checkout does not contain the separate parser repository; the Android app points at JitPack or an optional local composite checkout. That library depends on JVM/Android APIs and is not linkable from this SwiftUI target. No additional iPhone source is advertised until a native provider completes the same end-to-end flow.
