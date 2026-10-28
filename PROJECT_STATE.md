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

The app's ignored `local.properties` now opts into this checkout as a composite build. `settings.gradle` substitutes it for the normal JitPack dependency, so local parser edits are packaged into debug builds without publishing a fork first. The normal remote dependency remains the fallback when the opt-in property is absent.

## ManhuaTop repair

- Source ID: `TOPMANHUA`
- Domain: `manhuatop.org` (unchanged)
- Parser: `src/main/kotlin/org/koitharu/kotatsu/parsers/site/madara/en/TopManhua.kt`
- Root cause: ManhuaTop replaced its Madara/WordPress HTML with a custom frontend and JSON APIs. The old generic parser could no longer find manga cards. Its inherited authentication provider also searched for obsolete username/login elements, causing the source-settings popup.
- Fix: replaced the generic Madara subclass with a site-specific paged parser for discovery, search, filters, chapter data, and reader pages. It no longer advertises unsupported account authentication.
- Focused parser integration tests: catalogue list, pagination, title search, tags, details/chapters, reader pages/images, domain validation, and link resolution all passed against the live site.
- Live API checks: catalogue cards, chapter records, and reader image records returned successfully.
- App integration: Gradle dependency insight confirmed `com.github.KotatsuApp:kotatsu-parsers:4d1e521aef -> project :KotatsuParsers`.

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

After the ManhuaTop repair, `clean testDebugUnitTest assembleDebug` passed against the local parser composite build. Results: 13 unit tests, 0 failures, 0 errors, 1 skipped. The rebuilt APK SHA-256 is `5B9F284CEBA7F4955F48F660C432FB30F7D089322CE2B0CEC37E824CEDBE0560`. The first clean attempt repeated the known transient KSP/Hilt diagnostic; the immediate second clean build completed successfully.

## Unverified or pending

- A Samsung SM-X210 ran all 7 instrumentation tests successfully, including schema-27→29 source-data preservation, generated backup/restore and old-backup compatibility. An explicit `MainActivity` launch completed with `Status: ok`, and the debug process remained active until deliberately stopped.
- ManhuaTop UI navigation, Android WebView/Cloudflare behavior, reader rendering, and downloads still require an on-device test. The JVM integration tests do not replace this.
- Existing build warnings include translation placeholder warnings, `android:extractNativeLibs`/legacy packaging guidance, a Room transaction warning, Gradle 10 deprecations, and Kotlin/Android API deprecations. They do not block the current baseline build.

## Source Health blueprint progress

- M1 is complete: recovered repositories, baseline verification, local parser composite build and focused ManhuaTop repair.
- M2 is implemented: typed health/evidence states, additive `source_health` Room table and migration 27→28, transactional repository, TTL policy, shared eligibility policy and redacted diagnostics.
- Full unit regression passed: 32 tests, 0 failures, 0 errors, 1 skipped. Both `app-debug.apk` and `app-debug-androidTest.apk` compiled successfully.
- The M2 debug APK SHA-256 is `6154A6DA8CD3778DF665A1C6EDCFA069C3C6394B06F8F70B12B78544CFD4B711`.
- Android schema-27→29 source-data migration instrumentation passed on a Samsung SM-X210 as part of the final 7/7 passing device suite.
- M3 core probe infrastructure is implemented on the current checkpoint: real parser catalogue/details operations, typed exception classification, three-request global concurrency, same-domain serialization/pacing, progress, pause/resume and cancellation. Health UI/browser-session coordination remains pending.
- M3 full unit regression passed: 42 tests, 0 failures, 0 errors, 1 skipped. The debug APK rebuilt successfully with SHA-256 `C2C694A12D0B77C714D196DC1D103D953815D84D18118E5C92D7FA657AC9DC4B`.
- M4 is implemented on the current checkpoint: shared repository eligibility filtering for Explore/search/suggestions, static-broken safe assimilation, Source Catalog **Show hidden sources**, and typed status labels. Management and backups retain unavailable enabled sources.
- M4 full unit regression passed: 44 tests, 0 failures, 0 errors, 1 skipped. The debug APK rebuilt successfully with SHA-256 `63816CE0E8A30BA088A41F2F565F646496858D27D46E7F5FB1F6FF1631C06AC5`.
- M5 is implemented on the current checkpoint: additive migration 28→29 and capped repair ledger, local versioned recipe registry, two-attempt/cooldown/overlap policy, parser-level validation, rollback, interrupted-attempt recovery and the conservative `transient-bounded-retry@1` recipe. No configuration-mutating repair recipe is enabled.
- M5 full unit regression passed: 50 tests, 0 failures, 0 errors, 1 skipped. Both debug APKs compiled. The debug APK SHA-256 is `66279910F27673C9A8D1BEBBCFD1C46A51903F3157ED4B42E30F3111507ED3D0`; the instrumentation APK SHA-256 is `8ECB54FFDDF28EC64DCB7FFF34B59D6E66BBE2C8504AE1041D34E0B4D2524F33`.
- M8 UI foundation is implemented on the current checkpoint: Settings entry, typed overview/list, per-source Check/Fix, bounded **Check my sources**, explicitly confirmed **Scan all**, progress, pause/resume/cancel, and normal source opening for existing human verification flows.
- UI milestone full unit regression passed: 50 tests, 0 failures, 0 errors, 1 skipped. Both debug APKs compiled. The debug APK SHA-256 is `C2C49C17FF5A54BB5827FF9E9D18412B3EABC878EFF2259D190DE3BC963ACB8A`; the instrumentation APK SHA-256 is `CBFEE0E2801631B98B4F0B269E2A2D0F1FC22DE41401C4799254128354D7D50C`.
- M6 offline static audit is complete for all 1,256 generated source IDs. It matches the generated enum exactly: 374 static-broken, 882 not statically broken, no missing/extra/duplicate IDs and no broken-flag mismatches. The versioned inventory is `docs/SOURCE_STATIC_AUDIT.csv` and its generator is `scripts/audit-kotatsu-sources.ps1`.
- Upgrade/data-safety coverage seeds a schema-27 source record and verifies it survives migrations 27→28→29 field-for-field, while backup instrumentation checks that every supported backup section is present. Migration, generated backup/restore and old-backup compatibility passed on a Samsung SM-X210. The user transfer/rollback procedure is documented in `docs/UPGRADE_AND_DATA_SAFETY.md`.
- Batch-runner stress coverage now scans all 1,256 generated-source slots with fake probes while enforcing the three-request ceiling, and separately cancels an in-flight 100-source scan before queued probes start. The focused five-test batch-runner suite and full regression passed. Full result: 52 tests, 0 failures, 0 errors, 1 skipped; both debug APKs compiled. The debug APK SHA-256 remains `C2C49C17FF5A54BB5827FF9E9D18412B3EABC878EFF2259D190DE3BC963ACB8A`; the rebuilt instrumentation APK SHA-256 is `4737DF210CBCCDF3F68BE9523BC47D7D2E6867748194F9AF44F3D015F6E404EC`.
- M7 now has deterministic offline integration fixtures for the dominant Madara and MangaReader families. They instantiate the real local-composite `AQUAMANGA` and `CYPHERSCANS` parsers and cover catalogue, details, chapters, tags and reader pages through an in-memory responder that fails any unexpected request. The focused two-test suite and full regression passed without contacting live sites. Full result: 54 tests, 0 failures, 0 errors, 1 skipped; both debug APKs compiled. APK hashes are unchanged: debug `C2C49C17FF5A54BB5827FF9E9D18412B3EABC878EFF2259D190DE3BC963ACB8A`, instrumentation `4737DF210CBCCDF3F68BE9523BC47D7D2E6867748194F9AF44F3D015F6E404EC`.
- Source Health UI now exposes explicit Details and Open/Verify actions, capped repair history, reversible per-source manual override, and shareable redacted diagnostics. Its persistent **Auto-fix safe problems** switch defaults on and only runs matching whitelisted recipes after user-initiated checks, sequentially after a batch scan. Export formatting re-sanitizes evidence and history and has a dedicated secret-leak test.
- The post-UI full clean regression passed after the documented second clean pass cleared the known KSP/Hilt generated-output defect: 55 tests, 0 failures, 0 errors, 1 skipped; both APKs compiled. Debug APK SHA-256: `B732D90F11E340FB1EBD47CB97922E180F999DC6CDA8EF228E910DDFE3880CE2`. Instrumentation APK SHA-256: `2BB1A53DEF9B90ECA25AD27F13EC7D5E3084FE9FB93125C9BA5E7BCF86384612`.
- Human verification coordination is now one-shot: opening a source marked verification/login-required uses the existing list/browser/auth flow, and returning to Source Health triggers one catalogue/details recheck without automatically reopening the browser. Strong Cloudflare markers in HTTP 200 HTML are classified as verification-required; ordinary 200/error HTML is left to parser validation. Archived upstream issue themes are recorded as hypotheses in `docs/SOURCE_AUDIT_RESULTS.md`.
- The final clean regression for this checkpoint passed on its first run: 60 tests, 0 failures, 0 errors, 1 skipped across 14 suites; both APKs compiled. Debug APK SHA-256: `1F0BF3BDF409124784CF1DE06E757B76962EB81686E8EB9670A96357DF1656A7`. Instrumentation APK SHA-256: `2BB1A53DEF9B90ECA25AD27F13EC7D5E3084FE9FB93125C9BA5E7BCF86384612`.
- The 21 blueprint acceptance cases and their exact offline/device/live limitations are tracked in `docs/ACCEPTANCE_STATUS.md`.
- A completion audit found and fixed two remaining eligibility bypasses: typed source-name suggestions and recommendations with **include disabled sources** had read the raw parser enum directly. Both now use `MangaSourcesRepository.queryParserSources(...)`, so confirmed-unavailable/parser-broken sources are excluded while verification/login/temporary states and external plugins remain available. Source Health cards also link directly to existing source settings for future manual domain overrides followed by explicit **Check** validation.
- This eligibility/UI checkpoint compiled after the documented KSP/Hilt recovery path. Full JVM result: 60 tests, 0 failures, 0 errors, 1 skipped across 14 suites. Both APKs compiled. Debug APK SHA-256: `FE9059CCA05C36B473C291181165EA14692C94C9141F0286E051C2396A44F644`; instrumentation APK SHA-256: `2BB1A53DEF9B90ECA25AD27F13EC7D5E3084FE9FB93125C9BA5E7BCF86384612`.
- Device instrumentation exposed a real legacy metadata round-trip defect: empty alternate-title and author collections were persisted as empty strings and restored as one blank entry. `EntityMapping` now persists empty collections as `null`, filters legacy blank values, and has two JVM regression tests. The final corrected device suite passed 7 tests with no failures.
- Current complete JVM/build result: 62 tests, 0 failures, 0 errors, 1 skipped across 15 suites; both APKs compiled. Debug APK SHA-256: `E9743999887BEC53834991C157E3B82A616E8347F581DB3B016F40637D30F48A`. Instrumentation APK SHA-256: `9E7C6FE7FFDBE9E91B739A16F50C607467FD7258955D647079C0D86D10C381E1`.
- Final device result: 7 instrumentation tests, 0 failures, 0 errors, 0 skipped on Samsung SM-X210 (Android 14). The rebuilt instrumentation APK SHA-256 is `9E7C6FE7FFDBE9E91B739A16F50C607467FD7258955D647079C0D86D10C381E1`; the debug APK remains `E9743999887BEC53834991C157E3B82A616E8347F581DB3B016F40637D30F48A`.
- A completion audit found that the existing broken-manga Auto Fix moved favorites/history/tracking but omitted page bookmarks. `MigrateUseCase` now migrates bookmarks transactionally only when the old chapter can be mapped by branch plus volume/number or bounded index fallback; unmappable bookmarks remain on the original manga. Stored history percentage is retained instead of being cleared before normal recalculation. The new Hilt/Room fixture also verifies category membership, chapter/page/scroll/timestamps, every bookmark field and the no-delete fallback. It compiles; its tablet execution is pending after the SM-X210 disconnected. All 62 JVM tests still pass, and both APKs compile. Current hashes: debug `D139DA2466E46AF3A3EA2BBA8063D992D466172C7084F1FADFD92ED7D88E98D4`; instrumentation `9A28DB5FA15DC8E6E37817F05E52F341D9E301194FB3948E6516AC5D9210271B`.
- Exhaustive source scans now have Android-aware preflight and per-probe runtime safeguards. They stop on offline, metered, Data Saver, Battery Saver or uncharged-below-20-percent conditions; prioritized personal scans only block offline/Data Saver. The new runtime-change regression proves queued probes do not continue after conditions become unsafe. Focused safety/batch result: 8 tests passed. Full JVM result: 65 tests, 0 failures, 0 errors, 1 skipped across 16 suites; both APKs compiled. Debug APK SHA-256: `C27A9094353ABD69AF6F87091C742C2814259DEB5655A812BE77E84BA3D9D35B`; instrumentation APK SHA-256: `C7253A695DDB5E6D8CF21E5999C0C9D21F2FEECD7A1833155C7906660E75EFBA`.
- Source discovery now has an explicit tested composition boundary for NSFW, locale and health eligibility. A health `WORKING` override cannot bypass NSFW, **Show hidden sources** changes only health visibility rather than user filters, and confirmed-unavailable health metadata cannot hide local manga or third-party plugin sources. Focused result: 11 tests passed. Full JVM/build result: 69 tests, 0 failures, 0 errors, 1 skipped across 17 suites; both APKs compiled. Debug APK SHA-256: `3AFD60FCEDEFA3944001E2335739D37E440F00515EE47704E6A858EBBA6E63CF`; instrumentation APK SHA-256: `C7253A695DDB5E6D8CF21E5999C0C9D21F2FEECD7A1833155C7906660E75EFBA`.
- A new Hilt/Room repository fixture covers the complete confirmed-shutdown and recovery boundary: default discovery/pinned lists hide the source, debug **Show hidden** paths retain it, a meaningful success restores it, and enabled/pinned/order/last-used/Cloudflare settings plus favorite category, history, bookmark and manga records never change. The complete current instrumentation suite passed 9 tests with 0 failures, 0 errors and 0 skips on the Medium_Tablet API-35 emulator, including this fixture and `MigrateUseCaseTest`. The exact current debug APK cold-launched with `Status: ok` and remained active until deliberately stopped. Debug APK SHA-256: `3AFD60FCEDEFA3944001E2335739D37E440F00515EE47704E6A858EBBA6E63CF`; instrumentation APK SHA-256: `E984D30AEEA39A04BABE202E858690D9619282C56FC0398449431F393B549082`.
- A real exhaustive-scan report exposed a post-scan state defect: the probe phase reached 1,256/1,256, then the UI retained that completed progress while silently retrying every compatible auto-fix candidate. The operation model now switches to a named safe-auto-fix phase, caps automatic retries at 20 per scan, hides pause during the non-pausable repair phase while retaining cancel, and clears progress in every terminal path. Three focused operation regressions pass; eligibility coverage also explicitly distinguishes not-checked/expired from confirmed-broken states. Current full result: 73 JVM tests, 0 failures, 0 errors, 1 skipped across 18 suites; both APKs compile; all 9 instrumentation tests and the explicit cold launch pass on the Medium_Tablet API-35 emulator. Debug APK SHA-256: `917E3522B7B9A22E1FDC934576B34725AE0471877B5D4065A4928ABB9FB8CA28`; instrumentation APK SHA-256: `E984D30AEEA39A04BABE202E858690D9619282C56FC0398449431F393B549082`.
- The Source Health overview is now a real single-select filter row: **All**, **Working**, **Verification**, **Needs parser repair**, **Temporary**, **Hidden**, and **Not checked** show full-list counts and filter the cards immediately. Counts and filtering share one status mapping, and repository updates re-evaluate the active filter so a successfully validated repair leaves **Needs parser repair** and appears under **Working** without reopening the screen. Untested sources carrying the parser catalog's static broken flag now explain that provenance and direct the user to **Check**, instead of ambiguously saying only “Not checked yet.” The exact APK was exercised on the Medium_Tablet emulator: all seven chips were visible/clickable with live counts, selecting **Needs parser repair** checked the chip and showed only matching rows. Full result: 75 JVM tests, 0 failures, 0 errors, 1 skipped across 19 suites; both APKs compile; all 9 instrumentation tests and an exact-APK cold launch pass. Debug APK SHA-256: `0FAE1E2EA15D64CAD9CB9B636AB47985D8F3779BA234619583C34CBAC0D677A6`; instrumentation APK SHA-256: `E984D30AEEA39A04BABE202E858690D9619282C56FC0398449431F393B549082`.
- Source Health now provides **Save or copy problem sites**. It creates a timestamped, redacted Markdown maintenance package from persisted/catalog-marked problem states, separates parser-code candidates from verification/login, temporary/network, repair/recheck and confirmed-unavailable groups, and includes a Codex-ready task plus required completion evidence. Website-derived diagnostic text is explicitly marked untrusted and is sanitized before export. **Copy for Codex** and **Save Markdown** were both exercised end-to-end on the Medium_Tablet emulator; the saved file was reopened and its header/candidate section verified. This is a developer handoff, not runtime code execution: compiled Kotlin parser changes still require the parser source repository, regression tests, a rebuild and a new APK. Full result: 77 JVM tests, 0 failures, 0 errors, 1 skipped across 19 suites; both APKs compile; all 9 instrumentation tests and the exact debug APK cold launch pass. Debug APK SHA-256: `561AB5345B942740C78E112C05583D98F6A0F47AC8E6D70E957D6EC365EC0B50`; instrumentation APK SHA-256: `E984D30AEEA39A04BABE202E858690D9619282C56FC0398449431F393B549082`.
- M6 live audit and additional evidence-driven shared parser fixes remain pending. No broad live source scan has been authorized or performed.
- Architecture, audit truth table and repair constraints are documented under `docs/`.

## Next safe phase

1. With explicit authorization, use the dashboard's paced scan controls for a live audit and prioritize shared parser defects.
2. Verify dashboard, ManhuaTop, browser verification, reader and download behavior manually on the Samsung SM-X210.
