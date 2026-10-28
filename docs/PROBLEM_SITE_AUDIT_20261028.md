# Problem-site audit — 2026-10-28

This audit covers the 19 parser-code candidates from the user-exported 586-source health report. The other report entries remain runtime classifications; DNS, server, regional, CAPTCHA/login, and timeout results are not treated as proof that a site permanently closed.

## Result summary

| Result | Sources | Notes |
|---|---|---|
| Repaired and live-validated | `HENTAI3ZCC`, `HENTAIENVY`, `READMANGA_RU`, `SEIMANGA`, `SHOJOSCANS` | Updated domains/selectors or shared parser behavior; representative catalogue/details/pages checks passed. |
| Healthy on recheck | `ENTHUNDERSCANS` | All focused live checks passed without a parser change; the exported failure was intermittent or stale. |
| Site Shutdown | `COMICK_FUN`, `KAIJUNO8`, `MANGAAY`, `MANGASEE`, `ONEPIECEEX`, `VCOMYCS` | Independent closure, migration, unrelated redirect, or parked-domain evidence. These are hidden from normal discovery without deleting user data. |
| Captcha / Login | `ALLHENTAI`, `MINTMANGA` | Parser/domain handling was updated where possible, but current access still requires authorization or verification. This is not a shutdown. |
| Partially repaired; external TLS remains | `HENTAI3` | Current detail selector is supported, but representative image requests still fail TLS validation. |
| Timeout | `MANGALIB`, `USAGI`, `YAOILIB` | Kept distinct from CAPTCHA/login and from permanent shutdown. JVM checks encountered timeout or JavaScript-challenge behavior. |
| Down Site — Needs Fix | `MANHWA18COM` | The domain now serves a different MyManga layout; catalogue/details/pages are not yet parsed successfully. |

## Parser work

- `HENTAI3ZCC`: migrated from `hentai3z.cc` to `18porncomic.com`, accepted both current and legacy title fields, skipped invalid links, deduplicated IDs, and retained valid thumbnail URLs.
- `SHOJOSCANS`: migrated from `violetscans.com` to `violetmanga.com`.
- MangaReader family: empty placeholder chapter links are ignored instead of aborting the complete details parse.
- Grouple family: added the current `cr-*` detail layout while preserving legacy selectors; `mintmanga.one` is now a known domain.
- Gallery Adults family: supports current description metadata and deduplicates catalogue IDs.
- `HENTAI3`: supports the current `a.main-cover` link.
- `HENTAIENVY`: supports the current `hnv-*` catalogue/detail/reader layout.
- Confirmed closed or parked sources have explicit parser `@Broken` reasons where needed.

Parser commit: `02e12d9f` (`Repair reported parser sources and mark closures`).

## App classification work

Source Health and exported maintenance reports now use separate categories:

- **Captcha / Login** — CAPTCHA, Cloudflare/browser verification, or account authorization is required.
- **Timeout** — the request exceeded the time boundary; it is not inferred to be permanently closed.
- **Down Site — Needs Fix** — parser failures, DNS/server/regional failures, rate limits, and repair/recheck states that are neither timeout nor verification.
- **Site Shutdown** — only independently verified permanent closure, replacement, unrelated redirect, or parked-domain evidence.

The six verified shutdown IDs are registered as confirmed unavailable. They are excluded from normal source discovery while their existing manga, favorites, history, bookmarks, and settings remain intact. A later meaningful successful probe can restore a revived source automatically, and a manual override remains reversible.

## Verification

- Deterministic parser-family fixtures cover Grouple, Manga18/Hentai3z, Gallery Adults/HentaiEnvy, and MangaReader empty-link behavior.
- Focused live checks passed for the five repaired sources and for `ENTHUNDERSCANS`.
- Full app JVM result: 96 tests, 0 failures, 0 errors, 1 skipped across 22 suites.
- `testDebugUnitTest`, `:app:unitTestClasses`, `assembleDebug`, and `assembleDebugAndroidTest` all completed successfully.
- Debug APK SHA-256: `F4729DE66F3D2855D9C4A4DE08028BDCEA8101353705906270FEF646ACABB55A`.
- Instrumentation APK SHA-256: `0EF2C3B275D11083C3344BB01C7D7465182C766CB7217C102A0ACE44E1A34D6C`.
- The parser repository compiles. Its complete test task is a live-network catalogue sweep and was stopped after numerous unrelated pre-existing DNS, Cloudflare, SSL, parked-site, and server failures demonstrated that it is not a deterministic regression gate.

## Remaining limitations

- `ALLHENTAI`, `MINTMANGA`, and `HENTAI3` are not claimed fully repaired for the reasons above.
- `MANHWA18COM` still needs a parser rewrite for its new site implementation.
- `MANGALIB`, `USAGI`, and `YAOILIB` should be retried from the Android app/network before any parser or domain change is considered.
- The 567 non-parser candidates were classified from the captured probe evidence; they were not each independently researched as permanent closures.
