# Source Health Acceptance Status

Last updated: 2026-10-28

This matrix separates deterministic offline coverage from checks that require an Android device or explicit permission to contact live sources. `PARTIAL` does not mean a failed test; it means the complete end-to-end acceptance case has not been executed in this environment.

| # | Acceptance case | Status | Evidence / remaining limitation |
|---:|---|---|---|
| 1 | Meaningful working source remains visible | COVERED OFFLINE | evaluator and eligibility tests; real Madara/MangaReader fixture parsers return catalogue/details |
| 2 | 403/200 challenge remains visible, human verifies, parser restores | PARTIAL | 403 and HTTP 200 soft-challenge classification, eligibility and one-shot return coordination are unit-tested; actual WebView/cookie return requires a device |
| 3 | CAPTCHA loop stops without dead classification | COVERED OFFLINE / DEVICE PENDING | challenge status is never dead and the coordinator emits one recheck only; WebView behavior is unverified on-device |
| 4 | Login required remains visible | COVERED OFFLINE | classifier/evaluator/eligibility tests |
| 5 | 429 honors Retry-After and never marks dead | COVERED OFFLINE | classifier, evaluator and repair precondition tests |
| 6 | DNS/timeout/offline/5xx remain temporary or unknown | COVERED OFFLINE | typed classifier/evaluator paths; no live network inference |
| 7 | Reviewed domain migration validates and rolls back | NOT ENABLED | intentionally no automatic domain-mutating recipe; requires a reviewed authentic mapping and dedicated tests |
| 8 | Browser works but selectors fail → parser broken/repair queue | COVERED OFFLINE | parse failure and eligibility tests; management UI retains the source |
| 9 | HTTP 200 error/challenge is never false working | COVERED OFFLINE | strong 200 challenge-marker test plus negative ordinary/error HTML tests; real success still requires parsed catalogue/details |
| 10 | Legitimate empty search is inconclusive | COVERED OFFLINE | evaluator regression test preserves prior working status |
| 11 | Confirmed shutdown hides without deleting user data | COVERED ON EMULATOR | evaluator/eligibility unit tests and the real Hilt/Room repository fixture pass; default hiding, **Show hidden**, enabled/pinned preference retention, favorites, category, history, bookmark and manga preservation, then recovery are verified |
| 12 | Recovered source returns to search | COVERED OFFLINE | meaningful-success recovery and eligibility tests |
| 13 | NSFW/locale/plugin settings remain independent | COVERED OFFLINE | the shared discovery filter has deterministic regressions proving health overrides cannot bypass NSFW or locale constraints, while confirmed-unavailable metadata cannot hide local manga or external plugin sources |
| 14 | Shared parser fix does not regress sibling sources | COVERED OFFLINE FOUNDATION | real Madara and MangaReader family fixtures cover catalogue/details/chapters/tags/pages; future shared fixes must add affected negative fixtures |
| 15 | Failed repair rolls back and stops looping | COVERED OFFLINE | repair engine, cooldown, two-attempt limit and rollback tests |
| 16 | Existing manga Auto Fix preserves progress/data | COVERED ON EMULATOR | `MigrateUseCase` transactionally preserves favorite categories, mapped chapter/page/scroll/percent history, and safely mappable page bookmarks; unmappable bookmarks remain on the original manga. The dedicated Hilt/Room fixture passed |
| 17 | Room upgrade preserves old data | COVERED ON DEVICE | schema-27→28→29 source-data preservation, generated backup/restore and old-backup compatibility passed on a Samsung SM-X210 |
| 18 | 1000+ scan is bounded, pausable and cancellable | COVERED OFFLINE / BACKGROUND DEVICE CHECK PENDING | 1,256 fake-source stress test, three-request ceiling, cancellation/pause coverage, runtime power/network guards, visible post-scan auto-fix phase, guaranteed progress cleanup and a 20-attempt auto-fix cap. A process-scoped session and foreground `dataSync` service now retain work/progress across screen recreation and app minimization; the state-reconnect regression passes. Exact-APK minimize/reopen validation is pending because the connected tablet lacked installation space |
| 19 | No secrets leak | COVERED OFFLINE / EXPORT UI ON EMULATOR | persistence, per-source diagnostic and aggregate problem-package tests inject token/cookie/password/authorization-like values and verify redaction. Copy and timestamped Markdown save both completed on the emulator; the saved package was reopened and inspected |
| 20 | Dead excluded; verification never filtered | COVERED OFFLINE / FILTER UI ON EMULATOR | shared eligibility policy feeds normal source lists, global search, typed source-name suggestions and recommendation candidates; regressions prove confirmed-unavailable/parser-broken/fixing are excluded while not-checked, expired, protected and temporary states remain eligible. Global search keeps querying eligible verification/temporary sources but gives the user independent persistent visibility toggles for verification, temporary and other runtime error rows; successful manga rows are always shown. Source Health now separates **Captcha / Login**, **Timeout**, **Down Site — Needs Fix**, and **Site Shutdown**; six independently verified closures are confirmed unavailable without deleting user data. The previous filter interaction passed on the emulator; exact-device inspection of the four renamed categories is pending. |
| 21 | Build/test APK and launch when device exists | COVERED OFFLINE; CURRENT DEVICE LAUNCH PENDING | 100 JVM tests pass with 0 failures and 1 skipped across 23 suites; `testDebugUnitTest`, the Studio compatibility task `:app:unitTestClasses`, and both current debug APK builds pass. The reader now force-redownloads one failed image automatically per page session, with four focused no-loop regressions. The preceding search-filter APK installed and launched on the Medium_Tablet API-35 emulator, and all 9 instrumentation tests passed at the preceding device checkpoint. The exact current reader-retry APK has not yet been installed on a device. |

## External validation still requiring user/environment action

- Manually verify Source Health UI, browser verification, reader, downloads and the repaired ManhuaTop source on the Samsung SM-X210.
- Re-scan the focused repaired sources from the Android app; do not infer permanent closure from CAPTCHA/login, timeout, DNS, server, or regional failures.
- Add a domain/canonicalization recipe only after an authentic mapping, transactional operation, rollback and deterministic source fixture exist.
