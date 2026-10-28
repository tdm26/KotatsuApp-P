# Source Health Architecture

## Purpose and boundaries

Source Health is an additive system for recording whether a manga source's parser is meaningfully usable. It does not replace source enablement, favorites, history, downloads, the existing manga migration/Auto Fix feature, or Kotatsu's CAPTCHA browser flow.

The system must never infer that a source is permanently unavailable from one request, a CAPTCHA, a login prompt, an empty search, a 403/429 response, device-offline state, DNS failure, timeout, or temporary server error. Structural website changes remain developer work that requires a tested parser update and rebuilt APK.

## Milestone status

- M1 — source recovery, baseline app build, separate parser checkout and local composite build: complete.
- M2 — persisted health state, evidence evaluator, eligibility policy and deterministic unit tests: implemented; schema-27→28→29 source-data preservation passed on a Samsung SM-X210.
- M3 — typed probe classification, bounded manual batch runner and one-shot health-UI verification return coordination: implemented. Existing human browser verification is preserved.
- M4 — shared catalog/search eligibility integration and Source Catalog hidden-status control: implemented; dedicated health dashboard remains pending.
- M5 — local versioned repair registry, bounded attempt ledger, parser validation and rollback framework: implemented. Its first executable recipe is a non-mutating transient retry; risky domain/cache/session recipes remain intentionally absent.
- M6 — full 1,256-source static audit: complete. Consented live audits remain pending and were not inferred from implementation work.
- M7 — representative offline Madara and MangaReader regression fixtures: implemented in the app integration suite. Additional shared parser fixes remain evidence-driven and pending a consented live audit.
- M8 — Source Health dashboard, manual scan controls and Settings integration: implemented; database migration passed on-device while manual UI verification remains pending.

## Data ownership

Health records live in the additive Room table `source_health`, introduced by migration 27→28. Repair attempts live in the additive `source_repair_history` table introduced by migration 28→29. The existing `sources` table remains authoritative for enabled, pinned, ordering, last-used and Cloudflare notification state. No foreign key is used because health records may later cover external plugin sources that are not represented by the parser enum.

The record stores:

- stable source ID;
- configured and last-known-good domains;
- typed status, error category and parser operation;
- whether human verification is required;
- meaningful-success and failure timestamps;
- consecutive failures and retry-after time;
- last remedy ID and sanitized root cause/evidence summary;
- confidence, optional user override, parser version, check time and expiry.

Credentials, cookies, CAPTCHA solutions and authenticated response bodies are not fields in this table. Diagnostic text is capped and common authorization/cookie/password/token/session values are redacted before persistence.

## State evaluation

`SourceHealthEvaluator` converts typed probe evidence into a record. Meaningful parser success resets failures and restores `WORKING`. Challenge, login, rate-limit, offline, transient, region restriction and parser failures remain distinct.

`CONFIRMED_UNAVAILABLE` requires at least three failures separated across 24 hours plus independent confirmation, unless the source was explicitly removed at the owner's request. A later meaningful parser success restores `WORKING` automatically.

An empty search is inconclusive: it never increments source failures and cannot establish that a site is dead. A site that responds but cannot be parsed becomes `PARSER_BROKEN`, not unavailable.

## Eligibility policy

`SourceEligibilityPolicy` is the future shared decision point for catalog/search/suggestion eligibility:

- exclude `CONFIRMED_UNAVAILABLE`, `PARSER_BROKEN` and `FIXING` from normal cross-source execution;
- keep verification, login, rate-limit, temporary, regional and recheck states visible;
- allow a verified dynamic `WORKING` result to restore a source carrying stale static broken metadata;
- preserve a management/debug override that shows every source.

The policy is applied in `MangaSourcesRepository`, the shared provider used by Explore, global search, continued disabled-source search, typed source-name suggestions and source recommendations (including the **include disabled sources** recommendation mode). Confirmed-unavailable, parser-broken and fixing sources are skipped by default. Verification, login, rate-limit, temporary and regional states remain eligible. Static broken metadata can only be overridden by a meaningful dynamic `WORKING` result or explicit working override; an inconclusive timeout/challenge cannot restore it. External plugin and local sources bypass parser-health hiding entirely.

`UNKNOWN` is presented to users as **Not checked**: no trustworthy current classification exists. `STALE` is **Check expired**. Neither state is evidence of a broken site, so a normally registered source remains eligible. Likewise, temporary/DNS/timeout/rate-limit/device-network results do not hide a source. Only confirmed-unavailable, parser-broken or actively-fixing states are removed from normal discovery/execution; management and user-owned library data remain visible.

NSFW and locale filtering remain separate predicates composed with the health policy at the shared discovery boundary. The debug **Show hidden sources** option changes only health/static-broken visibility; it cannot bypass either user filter. Unit fixtures use real generated parser entries to lock down those combinations.

Source Catalog defaults to the same safe hidden policy and provides a **Show hidden sources** chip. When shown, each source includes its typed status reason. The Manage Sources list and backup saved-filter export deliberately request all enabled sources, including unavailable ones, so hiding never erases management access or backup coverage.

All registered parser IDs are now assimilated into the source registry. Static broken sources are inserted disabled and with `addedIn = 0`, preventing them from being presented as newly added or silently enabled by the global “all sources” preference.

## Persistence and concurrency

`SourceHealthRepository.record` evaluates and writes evidence within one Room transaction. Personal probe batches are capped at 100 records per repository read. The batch runner imposes a much smaller network concurrency and per-domain cooldown. Exhaustive scanning is manual-only.

## Probe execution

`SourceProbeRunner` uses the same `MangaRepository.Factory`, parser configuration, network stack, cookies and mirror behavior as normal app requests. It does not declare success from a homepage response. A catalogue probe must return actual manga; the deeper mode also loads and validates representative details.

The classifier keeps Cloudflare/CAPTCHA, login, rate limit, offline, DNS/timeout/TLS, server, region and parser failures distinct. HTTP 403 is conservatively treated as verification-required, while 404 and other client errors remain unknown rather than unavailable. `CloudFlareInterceptor` also recognizes strong Cloudflare markers in HTTP 200 HTML soft-challenge pages. It deliberately leaves generic 200 error HTML to normal parser classification so ordinary site errors do not create false verification prompts.

`SourceProbeBatchRunner` is manual/cold-flow infrastructure with:

- maximum three concurrent source probes;
- serialization of sources sharing a domain;
- 1.5-second per-domain pacing;
- a 20-second per-probe timeout;
- progress counts and typed results;
- pause/resume and coroutine cancellation;
- preflight and per-probe runtime checks that stop unsafe scans after connectivity or power conditions change;
- an upper input guard of 2,000 source IDs.

No scheduler or always-running background service has been added. M3 does not itself scan any live source; a caller must explicitly supply the source IDs and collect the flow.

## User interface and consent

**Settings → Sources → Source health** opens a dedicated dashboard. It groups typed outcomes, lists user-relevant and previously checked sources, shows sanitized evidence and exposes these actions:

- The category row is interactive, not a static summary. **All**, **Working**, **Verification**, **Needs parser repair**, **Temporary**, **Hidden**, and **Not checked** retain full-list counts while filtering the cards with one shared status mapping. Health repository updates re-run the active filter, so a successful catalogue/details validation moves a card from **Needs parser repair** to **Working** immediately.
- A parser-catalog `isBroken` flag is displayed as **Needs parser repair** even before this device has probed the source. Its evidence explicitly says it came from the parser catalog and asks the user to run **Check**. A browser-loadable home page is not sufficient to clear that state; catalogue and details parsing must return meaningful data.
- **Save or copy problem sites** snapshots all persisted or catalog-marked problem states into a redacted Markdown maintenance package. It groups parser-code candidates separately from verification/login, temporary/network, pending-recheck and confirmed-unavailable states; records stable source IDs, recorded domains, typed failures and sanitized evidence; embeds a Codex-ready repair request; and labels website-derived fields as untrusted data. The dialog can save a timestamped `.md` file for later attachment or copy the same request to the clipboard. Unknown/stale and working sources are omitted.

- **Check my sources** builds a maximum-100 list from library-linked, pinned, explicitly enabled, failing and recently used sources. It deliberately ignores the global **Enable all sources** preference so a personal check cannot silently become a bulk scan.
- **Check** performs a single catalogue-plus-details probe for one source.
- **Fix safely** appears only when the local registry has a recipe whose typed preconditions match the source.
- **Auto-fix safe problems** is persisted and enabled by default. It runs only matching local registry recipes after a user-initiated check or scan, sequentially after batch probing, while retaining the recipe attempt cap, cooldown, validation and rollback rules.
- **Verify / open** opens the normal Kotatsu list, preserving the existing human CAPTCHA/login resolution path. A one-shot `VerificationSessionCoordinator` rechecks the actual catalogue/details parser once when the user returns. If verification is still required, it records that status without opening another browser or creating a prompt loop.
- **Settings** opens that source's existing Kotatsu settings directly. A user can update its domain override there when a site has genuinely moved, then return and use **Check** for catalogue/details validation. This does not pretend a domain-only edit can repair a changed parser.
- **Details** shows the typed state, evidence and capped repair ledger; it also provides reversible per-source overrides and a share action that re-sanitizes every free-text field into a redacted diagnostic report.
- **Scan all** is manual-only and requires a warning/confirmation that it will contact many independent websites. It uses the same bounded batch runner and provides progress, pause, resume and cancel controls. It refuses offline, metered, Data Saver, Battery Saver or uncharged-below-20-percent conditions, and rechecks those constraints before every probe so a mid-scan network/power change stops the batch instead of writing hundreds of device-offline results. The smaller **Check my sources** path blocks offline/Data Saver but remains available on metered or low-power devices. When probing finishes, progress switches from **X of Y checked** to a named **Safe auto-fix X of Y** phase rather than leaving a completed scan looking stuck. Post-scan auto-fix is capped at 20 compatible sources per run; additional results remain available for review/manual repair. Completion, cancellation, safety stops and errors all clear the operation indicator.

The dashboard does not scan on open, schedule background checks, auto-accept a domain move, or treat a CAPTCHA/login/rate limit as a dead site. No live scan was run while implementing or testing the UI.

## What can auto-fix

Only versioned, whitelisted, reversible operations may run on-device: targeted cache invalidation, paced retry, reviewed domain/canonical URL mapping, source-scoped session guidance/cleanup with consent, and verified constrained configuration changes. Kotlin parser, protocol, selector or anti-bot integration changes cannot be rewritten by the installed APK.

The maintenance-package exporter is the bridge for those code-dependent cases. It does not download or execute code and does not claim to repair a parser. A developer or Codex must inspect the real parser repository, reproduce the failure, add deterministic regression coverage, change the parser source, validate meaningful catalogue/details data and ship a rebuilt APK.

`SourceRepairEngine` only selects recipes from the local `SourceRepairRegistry`. Each recipe declares a stable ID/version, typed failure signature, exact operations, maximum attempts (hard-capped at two), cooldown, parser-level validation, revert action and regression test ID. Starting a repair records `FIXING` transactionally. Success requires a fresh raw `WORKING` result from catalogue-plus-details validation; user overrides do not count. Failure runs rollback and restores the prior health state. A failed rollback or stale interrupted repair becomes `RECHECK_PENDING` so it cannot be reported as fixed.

The ledger retains at most 20 sanitized attempts per source and prevents overlapping attempts, immediate repeats and reapplication after two attempts for the same recipe version. The only registered recipe, `transient-bounded-retry@1`, performs no persistent mutation and honors retry-after before making one normal parser probe. Domain changes, cache deletion, session clearing and parser-code changes are not currently executable recipes.

## Existing systems preserved

- `CaptchaHandler`, `CloudFlareInterceptor` and WebView verification remain the human-verification path.
- `MigrateUseCase` and the existing alternatives Auto Fix continue to handle manga migration, not source health. Its transactional data phase preserves favorite categories and reading history, migrates only bookmarks whose chapters map safely, and leaves unmappable bookmarks on the original manga.
- External plugin sources and local manga remain eligible and are never hidden by static parser metadata.
- No health transition deletes or rewrites manga, favorites, history, bookmarks, categories, pins or downloads.

## Test strategy

Current JVM tests cover meaningful success, 403 and HTTP 200 soft challenges, login, rate limiting, device offline, parser changes, legitimate empty results, permanent-unavailability proof, recovery, user overrides, source eligibility, NSFW/locale independence, local/plugin bypass, dashboard category partitioning and diagnostic redaction. One-shot verification-return tests prove that returning to the health screen requests exactly one parser recheck, including after host recreation, and cannot create an automatic retry loop. `MangaSourcesRepositoryTest` drives confirmed shutdown and recovery through the real Hilt/Room repositories while asserting that source preferences and user library records remain byte-for-byte equivalent. `MangaDatabaseTest` automatically includes migrations 27→28 and 28→29. The complete nine-test instrumentation suite passed on a Medium_Tablet API-35 emulator. The exact rebuilt APK was also cold-launched and the filter row was exercised through the emulator UI hierarchy.

M3 deterministic tests cover exception classification, bounded concurrency, same-domain serialization and pause/resume using fake probers. A registry-sized test runs 1,256 mock sources through the same batch runner and verifies that concurrency never exceeds three; separate tests verify cancellation and a mid-scan safety-state change stop before remaining probes start. Policy tests cover offline, Data Saver, metered-network, Battery Saver, low-battery and charging behavior. Real websites are not part of the unit suite; live source checks remain separate integration evidence.

M5 deterministic tests cover cooldown, the two-attempt ceiling, overlap rejection, meaningful validation, successful rollback and rollback-failure escalation. Redacted-report coverage injects credential-like values into both health evidence and repair history and verifies none survive export formatting. Schema-27→29 source-data migration passed on a Samsung SM-X210.

M7 deterministic integration fixtures instantiate the real `AQUAMANGA` Madara parser and `CYPHERSCANS` MangaReader parser from the local composite parser build. An in-memory HTTP interceptor serves versioned HTML fixtures for catalogue, details, chapters, tags and reader pages; unexpected requests fail the test, so this coverage cannot silently contact live sites.

The upgrade-safety instrumentation seeds a schema-27 source record, migrates through 27→28→29, validates the final schema, verifies every original source field and checks both additive tables. The broader generated-ZIP round trip exposed and led to a fix for blank alternate-title/author collection mapping. The final seven-test instrumentation suite passed on a Samsung SM-X210, including migration, generated backup/restore and old-backup compatibility. See `UPGRADE_AND_DATA_SAFETY.md` for the user procedure and rollback boundary.
